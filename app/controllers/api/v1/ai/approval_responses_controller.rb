# frozen_string_literal: true

# Respostas de aprovação pela IA (fase 34, D-05..D-08).
# - GET  /api/v1/ai/artes/:arte_id/approval_responses lista o histórico (mais recente primeiro).
# - POST /api/v1/ai/artes/:arte_id/approval_responses registra approved ou change_requested
#   pelo model ApprovalResponse (mesma validação arte_must_be_pending, mesmos broadcasts) e grava
#   source: ai. A arte só aceita resposta em pending ou revised; fora disso é 422 (field arte).
# - A busca da arte é agência-wide (a chave ak_ é única da agência).
class Api::V1::Ai::ApprovalResponsesController < Api::V1::Ai::BaseController
  before_action :set_arte

  def index
    render_envelope(
      data: Api::V1::Ai::ApprovalResponseSerializer.serialize_collection(
        @arte.approval_responses, arte_status: @arte.status
      ),
      meta: { arte_status: @arte.status }
    )
  end

  def create
    unless ApprovalResponse.decisions.key?(params[:decision].to_s)
      return render_error(
        code:   "bad_request",
        detail: "decision deve ser approved ou change_requested.",
        status: :bad_request
      )
    end

    # Mesmo padrão do portal do cliente: lock da arte para não competir com uma edição ou com
    # a resposta do cliente. RecordInvalid (arte fora de pending/revised) sobe para o 422 herdado.
    result = Arte.transaction do
      locked_arte = Arte.lock.find(@arte.id)
      response = locked_arte.approval_responses.build(
        decision: params[:decision], comment: params.permit(:comment)[:comment], source: :ai
      )
      response.save!
      { response: response, arte: locked_arte }
    end

    render_envelope(
      data: Api::V1::Ai::ApprovalResponseSerializer.serialize(
        result[:response], arte_status: result[:arte].reload.status
      ),
      status: :created
    )
  end

  private

  def set_arte
    @arte = Arte.find(params[:arte_id])
  end
end
