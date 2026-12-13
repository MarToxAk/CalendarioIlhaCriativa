# frozen_string_literal: true

# Pede a sincronizacao dos grupos de uma instancia (fase 34, D-11). Fonte unica do guard usado
# pelo botao Sincronizar do admin (Admin::WhatsappGroupsController#sync) e pelo endpoint da IA
# (POST /api/v1/ai/clients/:id/whatsapp_groups/sync): as duas portas tem o mesmo comportamento.
#
# Devolve um simbolo:
#   :not_connected  -- instancia ausente ou nao conectada; nada e gravado nem enfileirado
#   :already_syncing -- ja ha sync em andamento (estado ou cache de 15 s); nada e enfileirado
#   :started        -- estado syncing gravado e Whatsapp::SyncGroupsJob enfileirado
#   :enqueue_failed -- o enfileiramento falhou; o estado volta para idle
class Whatsapp::GroupSyncRequest
  def self.call(instance)
    new(instance).call
  end

  def initialize(instance)
    @instance = instance
  end

  # Instancia ausente/nao conectada NUNCA enfileira -- guard cedo, sem gravar estado.
  # Guard de cache de 15s (Pitfall 8) evita duplo-clique/sync-spam: so prossegue se conseguiu
  # ESCREVER a chave (mesmo precedente de #pull_fresh_qr, T-26-15). Esse TTL e mais curto que a
  # pior duracao possivel do job (3 tentativas x 30s de retry_on + timeouts HTTP), entao o guard
  # sozinho nao impede um segundo job concorrente para a mesma instancia depois que a chave
  # expira -- o check em groups_sync_syncing? cobre exatamente essa janela, gate no estado real
  # em vez de um TTL fixo (WR-02 do code review da fase 27).
  def call
    return :not_connected if @instance.nil? || !@instance.connected?

    # 31-REVIEW.md WR-02: o guard tem que enxergar TODAS as linhas-irmas (mesmo instance_name/
    # conexao fisica), nao so a linha do cliente atual -- com instancia compartilhada, cada irma
    # tem seu proprio id e seu proprio groups_sync_state, entao checar so
    # `@instance.groups_sync_syncing?` deixaria cada cliente passar pelo guard independentemente
    # e disparar seu proprio Whatsapp::SyncGroupsJob para a MESMA conexao fisica ao mesmo tempo,
    # correndo com batch_started_at diferentes na passada de desativacao do GroupSynchronizer.
    # `siblings` inclui `@instance` (D-05), entao continua cobrindo o caso "esta propria linha
    # esta syncing".
    return :already_syncing if @instance.siblings.groups_sync_syncing.exists?

    # Mesma razao acima para o cache key: `instance_name` (nao `id`) garante que o guard de 15s
    # tambem barra um segundo clique vindo do painel de OUTRO cliente-irmao, nao so re-cliques
    # do mesmo cliente.
    unless Rails.cache.write("wa_groups_sync_#{@instance.instance_name}", true, unless_exist: true, expires_in: 15.seconds)
      return :already_syncing
    end

    @instance.update!(groups_sync_state: :syncing, groups_sync_error: nil)
    enqueue_job
  end

  private

  # Sem o retorno ao estado idle, uma falha ao enfileirar deixaria a instancia presa em syncing
  # e o gate de irmas acima bloquearia todo sync futuro (T-34-19). A reversao e em melhor
  # esforco: uma falha dela nao pode mascarar o resultado :enqueue_failed.
  def enqueue_job
    job = Whatsapp::SyncGroupsJob.perform_later(@instance)
    return :started if job

    revert_to_idle
    Rails.logger.error("[Whatsapp::GroupSyncRequest] perform_later nao enfileirou o job (instancia=#{@instance.id})")
    :enqueue_failed
  rescue StandardError => e
    Rails.logger.error("[Whatsapp::GroupSyncRequest] falha ao enfileirar SyncGroupsJob (instancia=#{@instance.id}): #{e.class}: #{e.message}")
    revert_to_idle
    :enqueue_failed
  end

  def revert_to_idle
    # Libera tambem a chave de 15s: o job nao entrou na fila, entao o proximo pedido pode tentar.
    Rails.cache.delete("wa_groups_sync_#{@instance.instance_name}")
    @instance.update!(groups_sync_state: :idle)
  rescue StandardError => e
    Rails.logger.error("[Whatsapp::GroupSyncRequest] nao foi possivel voltar a instancia #{@instance.id} para idle: #{e.class}: #{e.message}")
  end
end
