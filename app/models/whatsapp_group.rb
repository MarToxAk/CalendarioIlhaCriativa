# frozen_string_literal: true

# Cache local de grupos do WhatsApp de uma instância (fase 27, GRUPO-01).
# Populado exclusivamente por Whatsapp::GroupSynchronizer via upsert_all — este
# model NUNCA fala com o Evolution. display_name é método puro (não
# before_save) porque upsert_all pula todos os callbacks (RESEARCH Pitfall 3).
# Fase 34 (D-10): `active` = ainda existe na Evolution; `selected` = escolhido para divulgacao
# (default true no banco; o sync insere grupos novos com selected false e nunca o sobrescreve).
class WhatsappGroup < ApplicationRecord
  belongs_to :whatsapp_instance
  # SEM dependent: — um grupo que some e desativado (fase 27), nunca apagado; a linha
  # divulgacao_grupos mantem o snapshot group_name/remote_jid independente disso (Pitfall 7 / DIVU-09).
  has_many :divulgacao_grupos

  scope :active_groups,   -> { where(active: true) }
  scope :inactive_groups, -> { where(active: false) }

  # Fase 34 (D-12): fonte unica de "grupo elegivel para divulgacao" — ainda existe na Evolution
  # (active) E foi escolhido (selected). Usada pela API de IA, pelo admin e pelo backstop do model.
  scope :available_for_divulgacao, -> { where(active: true, selected: true) }

  # subject nulo (Evolution issue #2124) -> nunca um rótulo em branco.
  # Reticências = U+2026 (um caractere), copy verbatim do 27-UI-SPEC.
  def display_name
    subject.presence || "Grupo sem nome (#{remote_jid.to_s.first(12)}…)"
  end
end
