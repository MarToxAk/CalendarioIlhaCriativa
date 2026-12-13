# frozen_string_literal: true

# Allowlist da resposta de aprovação na API de IA (fase 34, D-05/D-08): inclui a origem
# (source: "client" ou "ai") para distinguir o que a IA registrou do que o cliente decidiu.
module Api::V1::Ai::ApprovalResponseSerializer
  def self.serialize(response, arte_status:)
    {
      id:           response.id,
      arte_id:      response.arte_id,
      decision:     response.decision,
      comment:      response.comment,
      source:       response.source,
      responded_at: response.responded_at,
      created_at:   response.created_at,
      arte_status:  arte_status
    }
  end

  def self.serialize_collection(responses, arte_status:)
    responses.map { |r| serialize(r, arte_status: arte_status) }
  end
end
