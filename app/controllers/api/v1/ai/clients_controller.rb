# frozen_string_literal: true

class Api::V1::Ai::ClientsController < Api::V1::Ai::BaseController
  # Teto de ids por chamada do PATCH em lote (T-34-15).
  MAX_SELECTION_IDS = 500

  # page=abc / page=0 / page=-1 levantam Pagy::VariableError (supertipo do
  # OverflowError, que o base trata como 404): viram 400 estruturado em vez de 500.
  # Declarado aqui (e nao no base) porque este handler, por ser mais novo, tambem
  # casaria o OverflowError — por isso delega de volta ao page_overflow.
  rescue_from Pagy::VariableError do |e|
    next page_overflow if e.is_a?(Pagy::OverflowError)

    render_error(code: "bad_request", detail: "Parâmetro de paginação inválido.", status: :bad_request)
  end

  def summary
    # D-11: RecordNotFound automático → 404 via rescue_from herdado (T-24-07)
    client = Client.find(params[:id])

    # `group(:status).count` retorna chaves pelo RÓTULO do enum ("approved"), não
    # pelo inteiro — indexar por Arte.statuses["approved"] (1) devolvia sempre nil.
    counts = Arte.where(client_id: client.id).group(:status).count

    total                  = counts.values.sum
    approved_count         = counts["approved"].to_i
    pending_count          = counts["pending"].to_i
    change_requested_count = counts["change_requested"].to_i
    revised_count          = counts["revised"].to_i

    render_envelope(data: {
      client_id:             client.id,
      total:,
      approved_count:,
      pending_count:,
      change_requested_count:,
      revised_count:
    })
  end

  # Fase 32 (D-06, D-13): descoberta dos ids de grupo para o POST /api/v1/ai/divulgacoes.
  # Le SO o cache local de grupos (nunca fala com o Evolution) e SO os ativos, pela mesma
  # expressao e ordem do admin. Fase 34 (D-11): `selected` (true|false|all, default true) filtra
  # pela escolha de divulgacao e cada item devolve o flag; o default true mantem os ids listados
  # validos para `whatsapp_group_ids` (que so aceita grupos ativos e escolhidos). Valor invalido
  # (inclusive Array/Hash) -> 400. Inativos nunca sao listados. A fase 31 deu a cada cliente a SUA linha de instancia (e
  # os SEUS grupos), entao a lista continua isolada por cliente mesmo com conexao fisica
  # compartilhada — nunca consultar pelo nome da conexao. Cliente sem instancia -> 200 com
  # lista vazia (o POST correspondente falharia seguro em 422 "Selecione ao menos um
  # grupo"). Os `id` devolvidos sao os valores de `whatsapp_group_ids` do POST.
  def whatsapp_groups
    client = Client.find(params[:id])

    selected_filter = params.fetch(:selected, "true")
    unless selected_filter.is_a?(String) && %w[true false all].include?(selected_filter)
      return render_error(code: "bad_request", detail: "selected deve ser true, false ou all.", status: :bad_request)
    end

    groups = client.whatsapp_instance&.whatsapp_groups&.where(active: true) || WhatsappGroup.none
    groups = groups.where(selected: selected_filter == "true") unless selected_filter == "all"
    groups = groups.order(Arel.sql("subject ASC NULLS LAST")).order(:remote_jid)

    @pagy, @groups = pagy(groups, limit: per_page_param)

    render_envelope(
      data: Api::V1::Ai::WhatsappGroupSerializer.serialize_collection(@groups),
      meta: { pagination: pagination_meta(@pagy), sync: sync_status(client.whatsapp_instance) }
    )
  end

  # Fase 34 (D-11, D-13): dispara a sincronizacao dos grupos pelo MESMO servico do botao do admin
  # (Whatsapp::GroupSyncRequest: instancia conectada, nenhuma irma da mesma conexao sincronizando e
  # cache de 15 s por instance_name). 202 com o estado do sync; a IA acompanha por polling em
  # GET .../whatsapp_groups (meta.sync). 409 sync_in_progress se ja ha sync, 422 validation_error se
  # o cliente nao tem WhatsApp conectado, 503 enqueue_failed se o job nao entrou na fila (o estado
  # volta para idle, entao um novo pedido nao fica bloqueado). Grupos novos chegam desmarcados.
  def sync_whatsapp_groups
    client   = Client.find(params[:id])
    instance = client.whatsapp_instance

    case Whatsapp::GroupSyncRequest.call(instance)
    when :not_connected
      render_error(
        code: "validation_error", field: "base", status: :unprocessable_entity,
        detail: "O WhatsApp deste cliente não está conectado. Peça ao humano para parear o número no painel antes de sincronizar."
      )
    when :already_syncing
      render_error(
        code: "sync_in_progress", status: :conflict,
        detail: "Sincronização já em andamento. Acompanhe por GET /clients/:id/whatsapp_groups (meta.sync)."
      )
    when :enqueue_failed
      render_error(
        code: "enqueue_failed", status: :service_unavailable,
        detail: "Não foi possível iniciar a sincronização. Tente de novo em instantes."
      )
    else
      render_envelope(data: sync_status(instance.reload), status: :accepted)
    end
  end

  # Fase 34 (D-11): marca ou desmarca UM grupo para divulgacao. O grupo e resolvido SO pela linha de
  # instancia do proprio cliente e SO entre os ativos (Whatsapp::GroupSelection): grupo de outro
  # cliente, inativo, inexistente, sem instancia ou group_id nao numerico ("12abc") -> 404 generico.
  # `selected` e estrito (true, false, "true" ou "false"); qualquer outra coisa -> 400.
  def update_whatsapp_group
    client   = Client.find(params[:id])
    instance = client.whatsapp_instance
    raise ActiveRecord::RecordNotFound unless instance
    raise ActiveRecord::RecordNotFound unless params[:group_id].to_s.match?(/\A\d+\z/)

    selected = parse_selected_flag(params[:selected])
    if selected.nil?
      return render_error(code: "bad_request", detail: "selected deve ser true ou false.", status: :bad_request)
    end

    group_id = params[:group_id].to_i
    groups = Whatsapp::GroupSelection.new(instance).apply(
      selected_ids:   selected ? [ group_id ] : [],
      unselected_ids: selected ? [] : [ group_id ]
    )

    # WR-03: nunca serializar nil (NoMethodError -> 500); sem o grupo e 404 generico.
    group = groups.first
    raise ActiveRecord::RecordNotFound if group.nil?

    render_envelope(data: Api::V1::Ai::WhatsappGroupSerializer.serialize(group))
  end

  # Fase 34 (D-11): marca/desmarca VARIOS grupos de uma vez, tudo ou nada. Corpo:
  # { "selected_ids": [...], "unselected_ids": [...] } (cada chave, se presente, e uma lista de ids;
  # ao menos uma lista nao vazia, no maximo 500 ids no total, so ids numericos, nenhum id nas duas
  # listas; formato invalido em qualquer das duas e 400 e nada muda). Um id fora do escopo (outro
  # cliente, inativo, inexistente) -> 404 e NADA muda. 200 devolve os grupos afetados.
  def select_whatsapp_groups
    client   = Client.find(params[:id])
    instance = client.whatsapp_instance
    raise ActiveRecord::RecordNotFound unless instance

    # WR-02 (34-REVIEW): o tipo e validado ANTES de qualquer efeito. Um escalar, objeto ou item nao
    # escalar no lugar da lista (que o permit descartaria em silencio) e 400, para o lote nunca ser
    # aplicado pela metade com 200: so a chave ausente (ou null) conta como lista vazia.
    selected_ids   = raw_id_list(:selected_ids)
    unselected_ids = raw_id_list(:unselected_ids)
    if selected_ids.nil? || unselected_ids.nil?
      return bad_request("selected_ids e unselected_ids devem ser listas de ids numéricos.")
    end

    unless (selected_ids + unselected_ids).all? { |v| v.to_s.match?(/\A\d+\z/) }
      return bad_request("selected_ids e unselected_ids devem conter apenas ids numéricos.")
    end
    return bad_request("Informe selected_ids e/ou unselected_ids.") if selected_ids.empty? && unselected_ids.empty?

    selected_ids   = selected_ids.map(&:to_i)
    unselected_ids = unselected_ids.map(&:to_i)
    return bad_request("Um mesmo id não pode estar em selected_ids e unselected_ids.") if (selected_ids & unselected_ids).any?
    return bad_request("Envie no máximo #{MAX_SELECTION_IDS} ids por chamada.") if selected_ids.size + unselected_ids.size > MAX_SELECTION_IDS

    groups = Whatsapp::GroupSelection.new(instance).apply(selected_ids: selected_ids, unselected_ids: unselected_ids)

    render_envelope(data: Api::V1::Ai::WhatsappGroupSerializer.serialize_collection(groups))
  end

  private

  # Estado local do sync (so 3 chaves; nada de nomes, JIDs, token ou pareamento -- T-34-23).
  # Instancia ausente devolve os defaults.
  def sync_status(instance)
    {
      syncing:   instance&.groups_sync_syncing? || false,
      synced_at: instance&.groups_synced_at&.iso8601,
      error:     instance&.groups_sync_error
    }
  end

  # Lista de ids do corpo, sem filtrar nada em silencio: [] quando a chave esta ausente (ou null),
  # a lista crua quando e um Array de escalares (String/Integer) e nil quando o formato e invalido
  # (escalar, objeto ou itens nao escalares). Os valores seguem para a checagem numerica.
  def raw_id_list(key)
    value = params[key]
    return [] if value.nil?
    return nil unless value.is_a?(Array) && value.all? { |v| v.is_a?(String) || v.is_a?(Integer) }

    value
  end

  def bad_request(detail)
    render_error(code: "bad_request", detail: detail, status: :bad_request)
  end

  # true/false (JSON) ou "true"/"false" (form); qualquer outro valor devolve nil.
  def parse_selected_flag(value)
    case value
    when true, "true" then true
    when false, "false" then false
    end
  end
end
