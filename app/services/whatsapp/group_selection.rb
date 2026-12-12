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

      WhatsappGroup.transaction do
        raise ActiveRecord::RecordNotFound, "grupo nao encontrado" if scope.where(id: all_ids).count < all_ids.size

        now = Time.current
        # update_all nao toca updated_at sozinho.
        scope.where(id: selected_ids).update_all(selected: true, updated_at: now) if selected_ids.any?
        scope.where(id: unselected_ids).update_all(selected: false, updated_at: now) if unselected_ids.any?
      end

      scope.where(id: all_ids).order(Arel.sql("subject ASC NULLS LAST")).order(:remote_jid)
    end
  end
end
