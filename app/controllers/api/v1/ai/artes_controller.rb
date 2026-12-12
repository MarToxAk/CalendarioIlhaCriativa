# frozen_string_literal: true

# Contrato do POST /api/v1/ai/artes (fase 33):
# - O arquivo da arte é aceito em multipart/form-data, no campo media_file (D-01).
# - Arquivo + external_url juntos viram 422 pela regra do model (D-02).
# - external_url sozinho continua aceito, mas a arte não é divulgável até um humano
#   subir o arquivo (D-03).
# - A arte nasce pending e o cliente aprova pelo link; não há atalho de aprovação (D-05).
# - Tipo ou tamanho inválidos viram 422 com field "media_file" (D-08).
# - media_file que não é arquivo (texto, Hash, signed id) vira 400 bad_request.
# - Se o arquivo não puder ser gravado, a resposta é 503 storage_unavailable e a arte é
#   removida (um novo POST não duplica). Se a remoção também falhar, o 503 avisa que a arte
#   pode ter ficado criada, em vez de prometer que nada foi criado.
#
# Fase 34 (edição completa pela API de IA):
# - GET /artes/:id devolve qualquer arte, em qualquer status, para a IA conferir o estado
#   depois de editar (D-07). Busca agência-wide: a chave ak_ é única da agência.
# - PATCH (e PUT, sinônimo) /artes/:id altera title, caption, scheduled_on, approval_deadline,
#   platform, media_type e external_url (D-01). client_id e status nunca são aceitos: o status
#   só muda por approval_responses/mark_revised e a arte não troca de cliente.
# - Se legenda, link ou tipo de mídia mudaram, a arte volta para pending e o histórico de
#   approval_responses fica intacto (D-02, regra em Arte#return_to_pending_if_content_changed);
#   meta.returned_to_pending informa se a volta aconteceu.
# - PATCH sem nenhum campo editável, ou com platform/media_type fora do enum, é 400.
# - O arquivo novo (multipart, campo media_file) troca o anterior; arquivo + external_url
#   juntos seguem a regra arquivo OU link do model (422). O blob antigo é purgado pelo Active
#   Storage depois do commit (D-04). media_file que não é upload é 400 (T-33-01).
# - Arte em divulgação agendada, em andamento ou concluída não é editável: 422 validation_error
#   com field base; cancelar a divulgação agendada libera a edição (D-03).
# - Falha de storage no PATCH é 503 storage_unavailable e a arte fica exatamente como estava.
# - POST /artes/:id/mark_revised espelha o admin: change_requested -> revised; qualquer outro
#   status é 422 com field status (D-06).
# - GET /artes aceita status opcional (default approved) para a IA achar artes pending (D-07).

class Api::V1::Ai::ArtesController < Api::V1::Ai::BaseController
  # Falhas do envio dos bytes ao storage (Disk, S3/MinIO). Resolvidas por nome na hora do
  # rescue: o aws-sdk só é carregado quando o serviço S3 é usado, e sem ele nenhum erro
  # Aws pode ter sido levantado. Outros erros pós-commit (ex.: enfileirar job) não entram.
  STORAGE_FAILURE_CLASSES = %w[
    IOError
    SystemCallError
    ActiveStorage::IntegrityError
    Aws::Errors::ServiceError
    Seahorse::Client::NetworkingError
  ].freeze

  # Exceções internas (PATCH, mark_revised e filtro de status). Sobem de dentro do with_lock
  # (rollback) e viram resposta aqui.
  class EditBlocked < StandardError; end
  class MediaStorageUnavailable < StandardError; end
  class NotRevisable < StandardError; end
  class InvalidFilter < StandardError; end

  rescue_from InvalidFilter do |e|
    render_error(code: "bad_request", detail: e.message, status: :bad_request)
  end

  rescue_from EditBlocked do |e|
    render_error(code: "validation_error", detail: e.message, field: "base", status: :unprocessable_entity)
  end

  rescue_from NotRevisable do |e|
    render_error(code: "validation_error", detail: e.message, field: "status", status: :unprocessable_entity)
  end

  rescue_from MediaStorageUnavailable do
    render_error(
      code:   "storage_unavailable",
      detail: "Não foi possível gravar o novo arquivo da arte; nada foi alterado. Tente novamente.",
      status: :service_unavailable
    )
  end

  EDIT_BLOCKED_DETAIL = "Esta arte está em uma divulgação agendada, em andamento ou concluída e não pode ser " \
                        "editada. Cancele a divulgação agendada antes de editar, ou crie uma nova arte."

  NOT_REVISABLE_DETAIL = "Só é possível marcar como revisada uma arte com pedido de alteração " \
                         "(status change_requested)."

  def index
    # D-01/D-02: from e to são obrigatórios — 400 se ausentes
    raise ActionController::ParameterMissing.new("from e to são obrigatórios") unless params[:from].present? && params[:to].present?

    # D-07: status opcional; ausente mantém só as aprovadas (comportamento anterior).
    scope = Arte.where(status: status_filter).order(scheduled_on: :asc)

    # D-03: filtro opcional por client_id
    scope = scope.where(client_id: params[:client_id]) if params[:client_id].present?

    # D-04/D-05: parsear datas e filtrar período
    begin
      from = Date.parse(params[:from])
      to   = Date.parse(params[:to])
    rescue Date::Error
      render_error(code: "bad_request", detail: "Formato de data inválido. Use YYYY-MM-DD.", status: :bad_request)
      return
    end

    if from > to
      render_error(
        code:   "bad_request",
        detail: "O parâmetro 'from' deve ser anterior ou igual a 'to'.",
        status: :bad_request
      )
      return
    end

    scope = scope.where(scheduled_on: from..to)

    @pagy, @artes = pagy(scope, limit: per_page_param)
    render_envelope(
      data: Api::V1::Ai::ArteSerializer.serialize_collection(@artes),
      meta: { pagination: pagination_meta(@pagy) }
    )
  end

  # D-07: qualquer status. Id inexistente cai no 404 herdado.
  def show
    render_envelope(data: Api::V1::Ai::ArteSerializer.serialize(Arte.find(params[:id])))
  end

  def create
    return render_media_file_invalid if media_file_param_invalid?

    @arte = Arte.new(arte_params)
    begin
      @arte.save!
    rescue ActiveRecord::RecordInvalid
      raise
    rescue StandardError => e
      # O Active Storage envia os bytes em after_commit: se o storage falha, a linha da arte
      # (e do blob) já está gravada. Só uma falha de storage (STORAGE_FAILURE_CLASSES) com
      # arte persistida + anexo vira 503; qualquer outro erro segue como 500.
      raise unless storage_failure?(e) && @arte.persisted? && @arte.media_file.attached?

      Rails.logger.error("[ai/artes#create] falha ao gravar arquivo da arte ##{@arte.id}: #{e.class} - #{e.message}")
      return render_error(
        code:   "storage_unavailable",
        detail: storage_unavailable_detail(discarded: discard_orphan_arte),
        status: :service_unavailable
      )
    end

    render_envelope(data: Api::V1::Ai::ArteSerializer.serialize(@arte), status: :created)
  end

  # D-01..D-04: edita a arte; se o conteúdo aprovável mudou, ela volta para pending.
  def update
    return render_media_file_invalid if media_file_param_invalid?

    upload = params[:media_file].is_a?(ActionDispatch::Http::UploadedFile) ? params[:media_file] : nil
    attrs = edit_params
    return if enum_param_invalid?(attrs)
    return render_nothing_to_change if attrs.empty? && upload.nil?

    arte = Arte.find(params[:id])
    returned = false
    uploaded_blob = nil
    begin
      # WR-05 (34-REVIEW): o trabalho lento com o arquivo (ler o corpo para o checksum e enviar até
      # 50 MB ao storage) roda ANTES do lock. Segurar o FOR UPDATE da arte durante o upload travaria
      # a tela de aprovação do cliente (Client::ResponsesController, ApprovalResponses#create e
      # mark_revised usam o mesmo lock) e uma conexão do pool por causa de um S3 lento.
      blob = upload && build_blob(arte, upload)
      if blob
        # Atalho barato: arte já bloqueada não precisa de upload. A checagem que vale é a de dentro
        # do lock (uma divulgação pode ser criada durante o upload).
        raise EditBlocked, EDIT_BLOCKED_DETAIL if arte.locked_by_divulgacao?

        # Valida (tipo, tamanho, arquivo OU link) ANTES de enviar qualquer byte ao storage. O
        # blob já tem content_type e byte_size depois do build_after_unfurling.
        assign_edit(arte, attrs, blob)
        arte.validate!
        arte.reload # volta ao estado do banco: o with_lock recusa registro com mudanças não salvas

        # O Active Storage só envia o arquivo em after_commit; se o storage falhasse ali, a arte
        # ficaria apontando para um blob sem arquivo e o antigo já estaria em purge (34-RESEARCH,
        # achado 3). Por isso o upload vem antes do save: falhou, nada foi gravado.
        upload_blob(arte, blob, upload)
        uploaded_blob = blob
      end

      # with_lock recarrega a linha (FOR UPDATE): atribuir só depois dele. Dentro ficam só a checagem
      # de divulgação, a atribuição, a validação e o save!, sem I/O de storage. Sem return dentro do
      # bloco (no Rails 7.1+ ele faria commit). Se o lock levantar, o rescue abaixo apaga o arquivo
      # já enviado (discard_uploaded_blob), pois o blob nunca chegou ao banco.
      arte.with_lock do
        raise EditBlocked, EDIT_BLOCKED_DETAIL if arte.locked_by_divulgacao?

        assign_edit(arte, attrs, blob)
        returned = arte.return_to_pending_if_content_changed
        arte.validate!
        arte.save!
      end
    rescue StandardError
      discard_uploaded_blob(uploaded_blob)
      raise
    end

    render_envelope(
      data: Api::V1::Ai::ArteSerializer.serialize(arte),
      meta: { returned_to_pending: returned }
    )
  end

  # D-06: change_requested -> revised, como no admin (o broadcast de revisada é do model).
  def mark_revised
    arte = Arte.find(params[:id])
    arte.with_lock do
      raise NotRevisable, NOT_REVISABLE_DETAIL unless arte.change_requested?

      arte.revised!
    end

    render_envelope(data: Api::V1::Ai::ArteSerializer.serialize(arte))
  end

  private

  # Ausente = approved. Valor que não é chave do enum (inclusive Array/Hash) é 400, para não
  # virar "status IS NULL" e devolver uma lista vazia que esconderia o erro do agente.
  def status_filter
    return "approved" if params[:status].blank?

    value = params[:status]
    return value if value.is_a?(String) && Arte.statuses.key?(value)

    raise InvalidFilter, "Status inválido. Use: #{Arte.statuses.keys.join(', ')}."
  end

  # Campos editáveis pelo PATCH: os do POST menos client_id; status nunca (T-34-01).
  def edit_params
    params.permit(:title, :caption, :scheduled_on, :approval_deadline, :platform, :media_type, :external_url)
  end

  # Atribuir valor fora do enum levanta ArgumentError (500): valida antes. Devolve true
  # (e já respondeu 400) quando algum enum veio inválido.
  def enum_param_invalid?(attrs)
    { platform: Arte.platforms, media_type: Arte.media_types }.each do |field, mapping|
      value = attrs[field]
      next if value.blank? || mapping.key?(value.to_s)

      render_error(
        code:   "bad_request",
        detail: "#{field} inválido. Use: #{mapping.keys.join(', ')}.",
        status: :bad_request
      )
      return true
    end
    false
  end

  # Blob novo a partir do upload multipart: lê o arquivo para o checksum e identifica o tipo, mas não
  # grava no banco nem envia ao storage.
  def build_blob(arte, upload)
    ActiveStorage::Blob.build_after_unfurling(
      io: upload.open, filename: upload.original_filename, content_type: upload.content_type, record: arte
    )
  end

  # Envia os bytes do blob ao storage (fora de qualquer lock). Falha de storage vira 503; nesse ponto
  # nada foi gravado no banco.
  def upload_blob(arte, blob, upload)
    blob.upload_without_unfurling(upload.open)
  rescue StandardError => e
    raise unless storage_failure?(e)

    Rails.logger.error("[ai/artes#update] falha ao gravar arquivo da arte ##{arte.id}: #{e.class} - #{e.message}")
    raise MediaStorageUnavailable
  end

  # Aplica a edição em memória (campos + troca de mídia). Chamada duas vezes: na pré-validação, antes
  # do upload, e de novo dentro do lock, depois do reload da linha.
  def assign_edit(arte, attrs, blob)
    arte.assign_attributes(attrs)
    swap_media(arte, blob, attrs)
  end

  # D-01/D-04: troca arquivo por arquivo, link por arquivo ou arquivo por link, sem chamada
  # manual de purga (o Active Storage purga o blob antigo depois do commit). `blob` é o blob novo,
  # ainda não gravado, ou nil quando não há upload.
  def swap_media(arte, blob, attrs)
    if blob
      arte.media_file = blob
      # Troca de link por arquivo; se o corpo trouxe um link junto, o model responde 422.
      arte.external_url = nil unless attrs[:external_url].present?
    elsif attrs[:external_url].present? && arte.media_file.attached?
      arte.media_file = nil
    end
  end

  # Melhor esforço: apaga do storage o arquivo já enviado quando o save falhou e a arte não
  # chegou a apontar para ele. Se o blob foi gravado (a falha veio depois do commit), o arquivo
  # é da arte e fica. Nunca mascara o erro original.
  def discard_uploaded_blob(blob)
    return if blob.nil?
    return if blob.id && ActiveStorage::Blob.exists?(id: blob.id)

    blob.delete
  rescue StandardError => e
    Rails.logger.error("[ai/artes#update] falha ao apagar arquivo órfão #{blob.key}: #{e.class} - #{e.message}")
  end

  def render_nothing_to_change
    render_error(
      code:   "bad_request",
      detail: "Informe ao menos um campo para alterar: caption, title, scheduled_on, approval_deadline, " \
              "platform, media_type, external_url ou media_file.",
      status: :bad_request
    )
  end

  def arte_params
    params.permit(
      :title, :caption, :scheduled_on, :approval_deadline,
      :external_url, :platform, :media_type, :client_id, :media_file
    )
  end

  # T-33-01: o Active Storage trata uma String atribuída ao anexo como signed blob id.
  # Sem este guard, uma String vira 500 (assinatura inválida) e um signed id válido
  # reaproveitaria o blob de outra arte. Só um upload multipart real é aceito. Apenas
  # ausente (nil) e media_file="" passam: são exatamente os valores que o Active Storage
  # trata como "sem anexo" e que caem na regra do model. Qualquer outro valor que não seja
  # upload (" ", false, número, lista, texto, signed id) vira 400, nunca 500.
  def media_file_param_invalid?
    value = params[:media_file]
    return false if value.nil? || value == ""

    !value.is_a?(ActionDispatch::Http::UploadedFile)
  end

  def storage_failure?(error)
    STORAGE_FAILURE_CLASSES.any? do |name|
      klass = name.safe_constantize
      klass && error.is_a?(klass)
    end
  end

  # Best-effort (precedente cancel_unscheduled da fase 32): uma falha ao apagar não pode
  # mascarar o 503. Devolve true só quando a arte foi de fato removida; o dependent:
  # :purge_later do anexo limpa o blob depois. destroy devolve false (sem exceção) quando um
  # before_destroy aborta.
  def discard_orphan_arte
    return true if @arte.destroy

    Rails.logger.error("[ai/artes#create] arte órfã ##{@arte.id} não removida (destroy retornou false)")
    false
  rescue StandardError => e
    Rails.logger.error("[ai/artes#create] falha ao remover arte órfã ##{@arte.id}: #{e.class} - #{e.message}")
    false
  end

  # Só promete "nada foi criado" quando a limpeza funcionou; senão a arte pode existir sem
  # arquivo e repetir o POST duplicaria.
  def storage_unavailable_detail(discarded:)
    if discarded
      "Não foi possível gravar o arquivo da arte; nada foi criado. Tente novamente."
    else
      "Não foi possível gravar o arquivo da arte e a arte ##{@arte.id} pode ter ficado criada sem arquivo. " \
        "Confira as artes do cliente antes de tentar de novo."
    end
  end

  def render_media_file_invalid
    render_error(
      code:   "bad_request",
      detail: "media_file deve ser enviado como arquivo em multipart/form-data.",
      status: :bad_request
    )
  end
end
