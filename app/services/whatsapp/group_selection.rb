# frozen_string_literal: true

module Whatsapp
  # Marca e desmarca grupos de uma instancia para divulgacao (fase 34, D-10/D-11).
  #
  # O escopo e SEMPRE @instance.whatsapp_groups.active_groups: a linha de instancia do proprio
  # cliente (isolamento das fases 27/31) e so grupos que ainda existem na Evolution. Um id fora
  # desse escopo levanta ActiveRecord::RecordNotFound ANTES de gravar: tudo ou nada.
  class GroupSelection
    def initialize(instance)
      @instance = instance
    end

    # Devolve a relacao dos grupos afetados, na ordem do admin.
    def apply(selected_ids: [], unselected_ids: [])
      selected_ids   = Array(selected_ids).map(&:to_i).uniq
      unselected_ids = Array(unselected_ids).map(&:to_i).uniq
      raise ArgumentError, "um id nao pode estar em selected_ids e unselected_ids" if (selected_ids & unselected_ids).any?

      all_ids = selected_ids + unselected_ids
      scope   = @instance.whatsapp_groups.active_groups
      order   = Arel.sql("subject ASC NULLS LAST")

      affected = nil
      WhatsappGroup.transaction do
        # WR-03 (34-REVIEW): trava as linhas (FOR UPDATE, em ordem de id para nao haver deadlock entre
        # lotes) e confere pelo MESMO conjunto travado. O GroupSynchronizer desativa grupos com
        # update_all em outra conexao; sem o lock ele podia desativar um grupo entre a checagem e a
        # gravacao, e o lote era aplicado pela metade com sucesso. Com o lock o sync espera este commit;
        # e se ele ja desativou o grupo antes, o WHERE active = true o exclui e cai no 404 abaixo.
        locked = scope.where(id: all_ids).order(:id).lock.pluck(:id)
        raise ActiveRecord::RecordNotFound, "grupo nao encontrado" if locked.size < all_ids.size

        now = Time.current
        # update_all nao toca updated_at sozinho. Defesa em profundidade: se o numero de linhas
        # gravadas divergir do pedido, desfaz tudo (raise dentro da transacao) em vez de devolver 200.
        if selected_ids.any?
          written = scope.where(id: selected_ids).update_all(selected: true, updated_at: now)
          raise ActiveRecord::RecordNotFound, "grupo nao encontrado" if written != selected_ids.size
        end
        if unselected_ids.any?
          written = scope.where(id: unselected_ids).update_all(selected: false, updated_at: now)
          raise ActiveRecord::RecordNotFound, "grupo nao encontrado" if written != unselected_ids.size
        end

        # Carregada dentro da transacao (linhas ainda travadas): o resultado e o estado gravado, sem
        # nova consulta depois do commit que pudesse ver um grupo desativado no meio.
        affected = scope.where(id: all_ids).order(order).order(:remote_jid).load
      end

      affected
    end
  end
end
