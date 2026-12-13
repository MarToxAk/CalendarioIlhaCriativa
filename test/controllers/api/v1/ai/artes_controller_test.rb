# frozen_string_literal: true

require "test_helper"

class Api::V1::Ai::ArtesControllerTest < ActionDispatch::IntegrationTest
  AI_API_KEY = "ak_test_#{SecureRandom.hex(8)}"

  setup do
    @original_ai_key = ENV["AI_API_KEY"]
    ENV["AI_API_KEY"] = AI_API_KEY
    Rack::Attack.cache.store.clear if defined?(Rack::Attack)
    @auth_headers = {
      "Authorization" => "Bearer #{AI_API_KEY}",
      "Content-Type"  => "application/json"
    }
    # Sem Content-Type: o rack-test detecta o Rack::Test::UploadedFile em params e monta o
    # multipart com boundary. Um Content-Type JSON junto deixaria o teste enganoso.
    @multipart_headers = { "Authorization" => "Bearer #{AI_API_KEY}" }
    @client = Client.create!(name: "Cliente AI Teste", password: "SenhaIA123!", active: true)
  end

  teardown do
    ENV["AI_API_KEY"] = @original_ai_key
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/ai/artes — APIAI-01
  # ---------------------------------------------------------------------------

  test "GET sem autenticação retorna 401" do
    get "/api/v1/ai/artes?from=2026-06-01&to=2026-06-30",
        headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
    body = response.parsed_body
    assert_equal "unauthorized", body.dig("errors", 0, "code"),
                 "Esperado code='unauthorized', mas foi: #{body.dig('errors', 0, 'code').inspect}"
  end

  test "GET com from/to válidos retorna 200 com envelope" do
    get "/api/v1/ai/artes?from=2026-06-01&to=2026-06-30", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert body.dig("meta", "pagination", "total_count").is_a?(Integer),
           "Esperado meta.pagination.total_count Integer, mas foi: #{body.dig('meta', 'pagination').inspect}"
    assert_equal [], body["errors"],
                 "Esperado errors vazio, mas foi: #{body['errors'].inspect}"
  end

  test "GET sem from retorna 400" do
    get "/api/v1/ai/artes", headers: @auth_headers

    assert_equal 400, response.status
  end

  test "GET com data inválida retorna 400" do
    get "/api/v1/ai/artes?from=nao-e-data&to=2026-06-30", headers: @auth_headers

    assert_equal 400, response.status
    body = response.parsed_body
    assert_equal "bad_request", body.dig("errors", 0, "code"),
                 "Esperado code='bad_request', mas foi: #{body.dig('errors', 0, 'code').inspect}"
  end

  test "GET retorna somente artes approved" do
    Arte.create!(
      title:        "Arte Aprovada AI",
      scheduled_on: Date.new(2026, 6, 15),
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/approved.jpg",
      client:       @client,
      status:       :approved
    )
    Arte.create!(
      title:        "Arte Pendente AI",
      scheduled_on: Date.new(2026, 6, 15),
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/pending.jpg",
      client:       @client,
      status:       :pending
    )

    get "/api/v1/ai/artes?from=2026-06-01&to=2026-06-30", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert body["data"].any?, "Esperado ao menos uma arte aprovada"
    assert body["data"].all? { |a| a["status"] == "approved" },
           "Esperado apenas artes approved, mas encontrou: #{body['data'].map { |a| a['status'] }.uniq.inspect}"
  end

  test "GET filtra por client_id" do
    outro_cliente = Client.create!(name: "Outro Cliente AI", password: "OutroAI123!", active: true)

    Arte.create!(
      title:        "Arte do Cliente Principal",
      scheduled_on: Date.new(2026, 6, 15),
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/principal.jpg",
      client:       @client,
      status:       :approved
    )
    arte_outro = Arte.create!(
      title:        "Arte do Outro Cliente",
      scheduled_on: Date.new(2026, 6, 15),
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/outro.jpg",
      client:       outro_cliente,
      status:       :approved
    )

    get "/api/v1/ai/artes?from=2026-06-01&to=2026-06-30&client_id=#{@client.id}", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    ids_retornados = body["data"].map { |a| a["client_id"] }
    assert ids_retornados.all? { |id| id == @client.id },
           "Esperado somente artes do cliente #{@client.id}, mas encontrou client_ids: #{ids_retornados.uniq.inspect}"
    refute_includes body["data"].map { |a| a["id"] }, arte_outro.id,
                    "Arte do outro cliente não deveria aparecer no filtro por client_id"
  end

  test "GET retorna paginação no meta" do
    get "/api/v1/ai/artes?from=2026-06-01&to=2026-06-30", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    pagination_keys = body.dig("meta", "pagination").keys.sort
    assert_equal %w[page per_page total_count total_pages].sort, pagination_keys,
                 "Esperado chaves de paginação corretas, mas foi: #{pagination_keys.inspect}"
  end

  # ---------------------------------------------------------------------------
  # POST /api/v1/ai/artes — APIAI-02
  # ---------------------------------------------------------------------------

  test "POST com external_url retorna 201" do
    post "/api/v1/ai/artes",
         params: {
           title:        "Arte IA via Link",
           scheduled_on: Date.current.to_s,
           platform:     "instagram",
           media_type:   "image",
           client_id:    @client.id,
           external_url: "https://drive.google.com/file/ai-test"
         }.to_json,
         headers: @auth_headers

    assert_equal 201, response.status
    body = response.parsed_body
    assert_equal "link", body.dig("data", "media_source_type"),
                 "Esperado media_source_type='link', mas foi: #{body.dig('data', 'media_source_type').inspect}"
    assert_equal [], body["errors"],
                 "Esperado errors vazio, mas foi: #{body['errors'].inspect}"
  end

  test "POST com media_file em texto (JSON) retorna 400" do
    assert_no_difference "Arte.count" do
      post "/api/v1/ai/artes",
           params: {
             title:        "Arte IA com Upload",
             scheduled_on: Date.current.to_s,
             platform:     "instagram",
             media_type:   "image",
             client_id:    @client.id,
             media_file:   "blob_data_simulado"
           }.to_json,
           headers: @auth_headers
    end

    assert_equal 400, response.status
    body = response.parsed_body
    assert_equal "bad_request", body.dig("errors", 0, "code"),
                 "Esperado code='bad_request', mas foi: #{body.dig('errors', 0, 'code').inspect}"
  end

  test "POST multipart com media_file retorna 201 com upload e media_url (D-01, D-05, D-07)" do
    assert_difference "Arte.count", 1 do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
           headers: @multipart_headers
    end

    assert_equal 201, response.status
    body = response.parsed_body
    assert_equal "upload", body.dig("data", "media_source_type")
    assert_equal "pending", body.dig("data", "status")
    assert body.dig("data", "media_url").present?,
           "Esperado data.media_url presente, mas foi: #{body['data'].inspect}"
    assert_equal [], body["errors"]

    arte = Arte.find(body.dig("data", "id"))
    assert arte.media_file.attached?
    assert_nil arte.external_url
  end

  test "POST multipart com falha de storage responde 503 e não deixa arte órfã (T-33-05)" do
    falha = ->(*_args, **_opts) { raise IOError, "s3 fora do ar" }

    ActiveStorage::Blob.service.stub(:upload, falha) do
      assert_no_difference [ "Arte.count", "ActiveStorage::Attachment.count" ] do
        post "/api/v1/ai/artes",
             params:  multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
             headers: @multipart_headers
      end
    end

    assert_equal 503, response.status
    body = response.parsed_body
    assert_equal "storage_unavailable", body.dig("errors", 0, "code")
    assert_includes body.dig("errors", 0, "detail"), "nada foi criado"
    assert_nil body["data"]

    # Retry com o storage normal: cria exatamente uma arte, sem duplicata.
    assert_difference "Arte.count", 1 do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
           headers: @multipart_headers
    end
    assert_equal 201, response.status
  end

  test "POST multipart com falha de storage e limpeza que falha não promete que nada foi criado (WR-02)" do
    falha = ->(*_args, **_opts) { raise IOError, "s3 fora do ar" }

    Arte.test_block_destroy = true
    begin
      ActiveStorage::Blob.service.stub(:upload, falha) do
        assert_difference "Arte.count", 1 do
          post "/api/v1/ai/artes",
               params:  multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
               headers: @multipart_headers
        end
      end
    ensure
      Arte.test_block_destroy = false
    end

    assert_equal 503, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "storage_unavailable", error["code"]
    refute_includes error["detail"], "nada foi criado"
    assert_includes error["detail"], "pode ter ficado criada"
    assert_includes error["detail"], "##{Arte.order(:id).last.id}"
  end

  test "POST multipart com falha só ao enfileirar job não vira 503 de storage (WR-01)" do
    falha = ->(*_args, **_opts) { raise "fila fora do ar" }

    ActiveStorage::AnalyzeJob.stub(:perform_later, falha) do
      error = assert_raises(RuntimeError) do
        post "/api/v1/ai/artes",
             params:  multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
             headers: @multipart_headers
      end
      assert_equal "fila fora do ar", error.message
    end
  end

  test "POST multipart com arquivo e external_url retorna 422 (D-02)" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(
             external_url: "https://drive.google.com/file/ambos",
             media_file:   fixture_file_upload("sample.jpg", "image/jpeg")
           ),
           headers: @multipart_headers
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "Use arquivo OU link externo, não ambos", error["detail"]
    assert_equal "base", error["field"]
  end

  test "POST multipart com PDF disfarçado de .jpg retorna 422 (D-08, D-10)" do
    pdf = Tempfile.new([ "disfarce", ".jpg" ], binmode: true)
    begin
      pdf.write("%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n")
      pdf.flush

      assert_rejected_without_effects do
        post "/api/v1/ai/artes",
             params:  multipart_params(media_file: Rack::Test::UploadedFile.new(pdf.path, "image/jpeg")),
             headers: @multipart_headers
      end
    ensure
      pdf.close!
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "media_file", error["field"]
    assert_includes error["detail"], "imagem ou vídeo"
  end

  test "POST multipart com arquivo acima de 50MB retorna 422 (D-04, D-08)" do
    grande = Tempfile.new([ "grande", ".jpg" ], binmode: true)
    begin
      grande.write(file_fixture("sample.jpg").binread)
      grande.write("\0" * (50.megabytes + 1))
      grande.flush

      assert_rejected_without_effects do
        post "/api/v1/ai/artes",
             params:  multipart_params(media_file: Rack::Test::UploadedFile.new(grande.path, "image/jpeg")),
             headers: @multipart_headers
      end
    ensure
      grande.close!
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "media_file", error["field"]
    assert_includes error["detail"], "50MB"
  end

  test "POST multipart caption_only sem arquivo nem link retorna 422 (D-06)" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_type: "caption_only", media_file: ""),
           headers: @multipart_headers
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "base", error["field"]
    assert_equal "Precisa de arquivo ou link externo", error["detail"]
  end

  test "POST com media_file em campo de texto do formulário retorna 400" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: "abc"),
           headers: @multipart_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST com media_file Hash em JSON retorna 400" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: { io: "x" }).to_json,
           headers: @auth_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST com media_file só com espaço no formulário retorna 400, não 500 (CR-01)" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: " "),
           headers: @multipart_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST com media_file false em JSON retorna 400, não 500 (CR-01)" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: false).to_json,
           headers: @auth_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST com media_file como lista retorna 400 (CR-01)" do
    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: [ "abc" ]),
           headers: @multipart_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST com signed id de blob existente retorna 400 e não anexa o blob (T-33-01)" do
    blob = ActiveStorage::Blob.create_and_upload!(
      io:           file_fixture("sample.jpg").open,
      filename:     "sample.jpg",
      content_type: "image/jpeg"
    )

    assert_rejected_without_effects do
      post "/api/v1/ai/artes",
           params:  multipart_params(media_file: blob.signed_id).to_json,
           headers: @auth_headers
    end

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    assert_equal 0, ActiveStorage::Attachment.where(blob_id: blob.id).count
  end

  test "POST multipart sem autenticação retorna 401 e não cria arte" do
    assert_no_difference "Arte.count" do
      post "/api/v1/ai/artes",
           params: multipart_params(media_file: fixture_file_upload("sample.jpg", "image/jpeg"))
    end

    assert_equal 401, response.status
  end

  test "POST multipart com client_id inexistente retorna 422 sem efeitos" do
    assert_no_difference [ "Arte.count", "ActiveStorage::Attachment.count" ] do
      post "/api/v1/ai/artes",
           params:  multipart_params(client_id: 0, media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
           headers: @multipart_headers
    end

    assert_equal 422, response.status
  end

  test "GET lista artes criadas por upload somente sob o client_id do próprio cliente (D-12)" do
    outro_cliente = Client.create!(name: "Outro Cliente Upload", password: "OutroUp123!", active: true)

    ids = [ @client, outro_cliente ].to_h do |cliente|
      post "/api/v1/ai/artes",
           params:  multipart_params(client_id: cliente.id, media_file: fixture_file_upload("sample.jpg", "image/jpeg")),
           headers: @multipart_headers
      assert_equal 201, response.status
      [ cliente, response.parsed_body.dig("data", "id") ]
    end
    Arte.where(id: ids.values).update_all(status: Arte.statuses[:approved])

    hoje = Date.current.to_s
    ids.each do |cliente, arte_id|
      get "/api/v1/ai/artes?from=#{hoje}&to=#{hoje}&client_id=#{cliente.id}", headers: @auth_headers

      assert_equal 200, response.status
      data = response.parsed_body["data"]
      assert_equal [ arte_id ], data.map { |a| a["id"] }
      assert_equal "upload", data.first["media_source_type"]
      assert data.first["media_url"].present?
    end
  end

  test "POST sem external_url retorna 422" do
    post "/api/v1/ai/artes",
         params: {
           title:        "Arte IA Sem Midia",
           scheduled_on: Date.current.to_s,
           platform:     "instagram",
           media_type:   "image",
           client_id:    @client.id
           # sem external_url e sem media_file
         }.to_json,
         headers: @auth_headers

    assert_equal 422, response.status
    body = response.parsed_body
    assert body["errors"].any?,
           "Esperado errors não vazio (media_source_present), mas foi: #{body['errors'].inspect}"
  end

  test "POST sem autenticação retorna 401" do
    post "/api/v1/ai/artes",
         params: {
           title:        "Arte IA Sem Auth",
           scheduled_on: Date.current.to_s,
           platform:     "instagram",
           media_type:   "image",
           client_id:    @client.id,
           external_url: "https://drive.google.com/file/sem-auth"
         }.to_json,
         headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/ai/artes/:id e PATCH /api/v1/ai/artes/:id — fase 34 (D-01, D-02, D-07)
  # ---------------------------------------------------------------------------

  test "PATCH caption de arte approved volta para pending e mantém o histórico (D-02)" do
    arte = create_arte!(status: :pending)
    arte.approval_responses.create!(decision: :approved)
    assert arte.reload.approved?

    assert_no_difference "ApprovalResponse.count" do
      patch "/api/v1/ai/artes/#{arte.id}", params: { caption: "Nova legenda" }.to_json, headers: @auth_headers
    end

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal "Nova legenda", body.dig("data", "caption")
    assert_equal "pending", body.dig("data", "status")
    assert_equal true, body.dig("meta", "returned_to_pending")
    assert_equal [], body["errors"]
    assert arte.reload.pending?
  end

  test "PATCH só de title em arte approved mantém approved" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}", params: { title: "Só o título" }.to_json, headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal "approved", body.dig("data", "status")
    assert_equal "Só o título", body.dig("data", "title")
    assert_equal false, body.dig("meta", "returned_to_pending")
  end

  test "PUT é aceito como sinônimo do PATCH" do
    arte = create_arte!(status: :approved)

    put "/api/v1/ai/artes/#{arte.id}", params: { caption: "Via PUT" }.to_json, headers: @auth_headers

    assert_equal 200, response.status
    assert_equal "pending", response.parsed_body.dig("data", "status")
  end

  test "PATCH ignora status e client_id (T-34-01)" do
    outro_cliente = Client.create!(name: "Outro Cliente Patch", password: "OutroPatch123!", active: true)
    arte = create_arte!(status: :pending)

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { caption: "x", status: "approved", client_id: outro_cliente.id }.to_json,
          headers: @auth_headers

    assert_equal 200, response.status
    arte.reload
    assert arte.pending?
    assert_equal @client.id, arte.client_id
    assert_equal "x", arte.caption
  end

  test "PATCH sem campos retorna 400" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}", params: {}.to_json, headers: @auth_headers

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    assert_includes response.parsed_body.dig("errors", 0, "detail"), "Informe ao menos um campo"
    assert arte.reload.approved?
  end

  test "PATCH com platform inválido retorna 400 sem alterar a arte" do
    arte = create_arte!(status: :approved, caption: "Original")

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { caption: "Mudou", platform: "tiktok" }.to_json,
          headers: @auth_headers

    assert_equal 400, response.status
    assert_equal "platform inválido. Use: instagram, facebook, linkedin, whatsapp.",
                 response.parsed_body.dig("errors", 0, "detail")
    arte.reload
    assert_equal "Original", arte.caption
    assert arte.approved?
  end

  test "PATCH com media_type inválido retorna 400 sem alterar a arte" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}", params: { media_type: "gif" }.to_json, headers: @auth_headers

    assert_equal 400, response.status
    assert_equal "media_type inválido. Use: image, video, caption_only.",
                 response.parsed_body.dig("errors", 0, "detail")
    assert arte.reload.approved?
  end

  test "PATCH em arte inexistente retorna 404" do
    patch "/api/v1/ai/artes/0", params: { caption: "x" }.to_json, headers: @auth_headers

    assert_equal 404, response.status
    assert_equal "not_found", response.parsed_body.dig("errors", 0, "code")
  end

  test "PATCH sem chave retorna 401" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { caption: "x" }.to_json,
          headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
    assert arte.reload.approved?
  end

  test "GET /artes/:id devolve arte pending com as mesmas chaves do POST" do
    post "/api/v1/ai/artes",
         params: {
           scheduled_on: Date.current.to_s, platform: "instagram", media_type: "image",
           client_id: @client.id, external_url: "https://example.com/chaves.jpg"
         }.to_json,
         headers: @auth_headers
    assert_equal 201, response.status
    chaves_do_post = response.parsed_body["data"].keys.sort

    arte = create_arte!(status: :pending)
    get "/api/v1/ai/artes/#{arte.id}", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal chaves_do_post, response.parsed_body["data"].keys.sort
    assert_equal "pending", response.parsed_body.dig("data", "status")
    assert_equal [], response.parsed_body["errors"]
  end

  test "GET /artes/:id devolve arte em qualquer status" do
    %i[approved change_requested revised].each do |status|
      arte = create_arte!(status: status)
      get "/api/v1/ai/artes/#{arte.id}", headers: @auth_headers

      assert_equal 200, response.status
      assert_equal status.to_s, response.parsed_body.dig("data", "status")
    end
  end

  test "GET /artes/:id inexistente retorna 404" do
    get "/api/v1/ai/artes/0", headers: @auth_headers

    assert_equal 404, response.status
  end

  test "GET /artes/:id sem chave retorna 401" do
    arte = create_arte!(status: :pending)

    get "/api/v1/ai/artes/#{arte.id}", headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
  end

  # ---------------------------------------------------------------------------
  # PATCH /api/v1/ai/artes/:id — troca de mídia e bloqueio por divulgação (D-01, D-03, D-04)
  # ---------------------------------------------------------------------------

  test "PATCH multipart troca link por arquivo e volta para pending (D-01)" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
          headers: @multipart_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal "upload", body.dig("data", "media_source_type")
    assert_equal "pending", body.dig("data", "status")
    assert_equal true, body.dig("meta", "returned_to_pending")
    assert body.dig("data", "media_url").present?
    arte.reload
    assert arte.media_file.attached?
    assert_nil arte.external_url
  end

  test "PATCH multipart troca o arquivo e purga o blob antigo depois do commit (D-04)" do
    arte = build_arte_with_file!(status: :approved)
    blob_antigo = arte.media_file.blob

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      patch "/api/v1/ai/artes/#{arte.id}",
            params:  { media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
            headers: @multipart_headers
    end

    assert_equal 200, response.status
    assert_equal "pending", response.parsed_body.dig("data", "status")
    arte.reload
    assert arte.media_file.attached?
    refute_equal blob_antigo.id, arte.media_file.blob.id
    assert ActiveStorage::Blob.service.exist?(arte.media_file.blob.key), "o arquivo novo deveria estar no storage"
  end

  test "PATCH external_url em arte com arquivo troca para link e purga o blob antigo (D-04)" do
    arte = build_arte_with_file!(status: :approved)

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      patch "/api/v1/ai/artes/#{arte.id}",
            params:  { external_url: "https://example.com/novo-link.jpg" }.to_json,
            headers: @auth_headers
    end

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal "link", body.dig("data", "media_source_type")
    assert_equal "pending", body.dig("data", "status")
    arte.reload
    refute arte.media_file.attached?
    assert_equal "https://example.com/novo-link.jpg", arte.external_url
  end

  test "PATCH multipart com arquivo e external_url retorna 422 sem alterar nada" do
    arte = build_arte_with_file!(status: :approved)

    assert_no_difference [ "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ] do
      patch "/api/v1/ai/artes/#{arte.id}",
            params:  {
              external_url: "https://example.com/ambos.jpg",
              media_file:   fixture_file_upload("sample.jpg", "image/jpeg")
            },
            headers: @multipart_headers
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "Use arquivo OU link externo, não ambos", error["detail"]
    assert_equal "base", error["field"]
    arte.reload
    assert arte.approved?
    assert_nil arte.external_url
  end

  test "PATCH multipart com PDF disfarçado de .jpg retorna 422 sem Blob novo (T-34-10)" do
    arte = build_arte_with_file!(status: :approved)
    blob_antigo_id = arte.media_file.blob.id
    pdf = Tempfile.new([ "disfarce", ".jpg" ], binmode: true)
    begin
      pdf.write("%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n")
      pdf.flush

      assert_no_difference [ "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ] do
        patch "/api/v1/ai/artes/#{arte.id}",
              params:  { media_file: Rack::Test::UploadedFile.new(pdf.path, "image/jpeg") },
              headers: @multipart_headers
      end
    ensure
      pdf.close!
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "media_file", error["field"]
    assert_includes error["detail"], "imagem ou vídeo"
    arte.reload
    assert arte.approved?
    assert_equal blob_antigo_id, arte.media_file.blob.id
  end

  test "PATCH com media_file em texto (JSON) retorna 400 sem alterar a arte (T-34-03)" do
    arte = create_arte!(status: :approved)

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { caption: "x", media_file: "blob_data_simulado" }.to_json,
          headers: @auth_headers

    assert_equal 400, response.status
    assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    assert arte.reload.approved?
    assert_nil arte.caption
  end

  test "PATCH com signed id de blob existente retorna 400 e não anexa o blob (T-34-03)" do
    arte = create_arte!(status: :approved)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: file_fixture("sample.jpg").open, filename: "sample.jpg", content_type: "image/jpeg"
    )

    patch "/api/v1/ai/artes/#{arte.id}",
          params:  { media_file: blob.signed_id }.to_json,
          headers: @auth_headers

    assert_equal 400, response.status
    assert_equal 0, ActiveStorage::Attachment.where(blob_id: blob.id).count
    refute arte.reload.media_file.attached?
  end

  test "PATCH multipart com falha de storage responde 503 e não altera a arte (T-34-02)" do
    arte = build_arte_with_file!(status: :approved, caption: "Legenda original")
    blob_antigo_id = arte.media_file.blob.id
    falha = ->(*_args, **_opts) { raise IOError, "s3 fora do ar" }

    ActiveStorage::Blob.service.stub(:upload, falha) do
      assert_no_difference [ "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ] do
        assert_no_enqueued_jobs(only: ActiveStorage::PurgeJob) do
          patch "/api/v1/ai/artes/#{arte.id}",
                params:  { caption: "Nova legenda", media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
                headers: @multipart_headers
        end
      end
    end

    assert_equal 503, response.status
    body = response.parsed_body
    assert_equal "storage_unavailable", body.dig("errors", 0, "code")
    assert_includes body.dig("errors", 0, "detail"), "nada foi alterado"
    assert_nil body["data"]
    arte.reload
    assert_equal "Legenda original", arte.caption
    assert arte.approved?
    assert_equal blob_antigo_id, arte.media_file.blob.id
  end

  # --- WR-05 do 34-REVIEW: upload ao storage fora do lock da arte ---------------------------

  test "PATCH multipart envia o arquivo ao storage ANTES de abrir a transacao com FOR UPDATE (WR-05)" do
    arte = build_arte_with_file!(status: :approved, caption: "Original")
    base = Arte.connection.open_transactions
    service = ActiveStorage::Blob.service
    original = service.method(:upload)
    transacoes_no_upload = []
    espiao = lambda do |*args, **opts|
      transacoes_no_upload << Arte.connection.open_transactions
      original.call(*args, **opts)
    end

    service.stub(:upload, espiao) do
      patch "/api/v1/ai/artes/#{arte.id}",
            params:  { caption: "Nova legenda", media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
            headers: @multipart_headers
    end

    assert_equal 200, response.status
    assert_equal [ base ], transacoes_no_upload,
                 "o upload nao pode rodar dentro do with_lock (transacao aberta durante o envio ao storage)"
    assert_equal "pending", response.parsed_body.dig("data", "status")
    assert_equal "Nova legenda", arte.reload.caption
  end

  test "PATCH multipart com arquivo invalido recusa antes de qualquer byte chegar ao storage (WR-05)" do
    arte = build_arte_with_file!(status: :approved)
    chamadas = 0
    service = ActiveStorage::Blob.service
    original = service.method(:upload)
    espiao = lambda do |*args, **opts|
      chamadas += 1
      original.call(*args, **opts)
    end
    pdf = Tempfile.new([ "disfarce", ".jpg" ], binmode: true)
    begin
      pdf.write("%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n")
      pdf.flush

      service.stub(:upload, espiao) do
        patch "/api/v1/ai/artes/#{arte.id}",
              params:  { media_file: Rack::Test::UploadedFile.new(pdf.path, "image/jpeg") },
              headers: @multipart_headers
      end
    ensure
      pdf.close!
    end

    assert_equal 422, response.status
    assert_equal "media_file", response.parsed_body.dig("errors", 0, "field")
    assert_equal 0, chamadas, "validou so depois de enviar ao storage"
  end

  test "PATCH multipart em arte com divulgacao agendada recusa sem enviar nada ao storage (WR-05)" do
    arte = build_arte_with_file!(status: :approved, caption: "Original")
    make_divulgacao!(arte)
    chamadas = 0
    service = ActiveStorage::Blob.service
    original = service.method(:upload)
    espiao = lambda do |*args, **opts|
      chamadas += 1
      original.call(*args, **opts)
    end

    service.stub(:upload, espiao) do
      patch "/api/v1/ai/artes/#{arte.id}",
            params:  { media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
            headers: @multipart_headers
    end

    assert_equal 422, response.status
    assert_equal "base", response.parsed_body.dig("errors", 0, "field")
    assert_equal 0, chamadas
  end

  test "PATCH multipart: divulgacao criada durante o upload da 422 dentro do lock e apaga o arquivo orfao (WR-05)" do
    arte = build_arte_with_file!(status: :approved, caption: "Original")
    blob_antigo_id = arte.media_file.blob.id
    service = ActiveStorage::Blob.service
    original = service.method(:upload)
    chaves = []
    # Durante o upload (fora do lock) outra porta agenda uma divulgacao da arte.
    espiao = lambda do |*args, **opts|
      chaves << args.first
      original.call(*args, **opts)
      make_divulgacao!(arte)
    end

    service.stub(:upload, espiao) do
      assert_no_difference [ "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ] do
        patch "/api/v1/ai/artes/#{arte.id}",
              params:  { caption: "Mudou", media_file: fixture_file_upload("sample.jpg", "image/jpeg") },
              headers: @multipart_headers
      end
    end

    assert_equal 422, response.status
    assert_equal "base", response.parsed_body.dig("errors", 0, "field")
    assert_equal 1, chaves.size
    assert_not service.exist?(chaves.first), "o arquivo enviado antes do lock precisa ser apagado quando o lock recusa"
    arte.reload
    assert_equal "Original", arte.caption
    assert arte.approved?
    assert_equal blob_antigo_id, arte.media_file.blob.id
  end

  test "PATCH em arte com divulgação agendada retorna 422 e cancelar libera a edição (D-03)" do
    arte = build_arte_with_file!(status: :approved, caption: "Original")
    divulgacao = make_divulgacao!(arte)

    patch "/api/v1/ai/artes/#{arte.id}", params: { caption: "Mudou" }.to_json, headers: @auth_headers

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "validation_error", error["code"]
    assert_equal "base", error["field"]
    assert_includes error["detail"], "divulgação"
    arte.reload
    assert_equal "Original", arte.caption
    assert arte.approved?

    divulgacao.cancelar!

    patch "/api/v1/ai/artes/#{arte.id}", params: { caption: "Mudou" }.to_json, headers: @auth_headers

    assert_equal 200, response.status
    assert_equal "Mudou", response.parsed_body.dig("data", "caption")
    assert_equal "pending", response.parsed_body.dig("data", "status")
  end

  test "PATCH em arte com divulgação em andamento ou concluída retorna 422 (D-03)" do
    %i[em_andamento concluida].each do |status|
      arte = build_arte_with_file!(status: :approved, caption: "Original")
      make_divulgacao!(arte).update_column(:status, Divulgacao.statuses.fetch(status.to_s))

      assert_no_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        patch "/api/v1/ai/artes/#{arte.id}",
              params:  { external_url: "https://example.com/#{status}.jpg" }.to_json,
              headers: @auth_headers
      end

      assert_equal 422, response.status, "status #{status}"
      assert_equal "base", response.parsed_body.dig("errors", 0, "field")
      arte.reload
      assert_equal "Original", arte.caption
      assert arte.media_file.attached?
      assert arte.approved?
    end
  end

  test "PATCH em arte com divulgação só cancelada é permitido (D-03)" do
    arte = build_arte_with_file!(status: :approved)
    make_divulgacao!(arte).update_column(:status, Divulgacao.statuses.fetch("cancelada"))

    patch "/api/v1/ai/artes/#{arte.id}", params: { caption: "Livre" }.to_json, headers: @auth_headers

    assert_equal 200, response.status
  end

  # ---------------------------------------------------------------------------
  # POST /api/v1/ai/artes/:id/mark_revised e filtro status — fase 34 (D-06, D-07)
  # ---------------------------------------------------------------------------

  test "POST mark_revised em arte change_requested marca como revised (D-06)" do
    arte = create_arte!(status: :change_requested)

    post "/api/v1/ai/artes/#{arte.id}/mark_revised", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal "revised", response.parsed_body.dig("data", "status")
    assert_equal [], response.parsed_body["errors"]
    assert arte.reload.revised?
  end

  test "POST mark_revised em arte fora de change_requested retorna 422 com field status" do
    %i[pending approved revised].each do |status|
      arte = create_arte!(status: status)

      post "/api/v1/ai/artes/#{arte.id}/mark_revised", headers: @auth_headers

      assert_equal 422, response.status, "status #{status}"
      error = response.parsed_body.dig("errors", 0)
      assert_equal "validation_error", error["code"]
      assert_equal "status", error["field"]
      assert_equal status.to_s, arte.reload.status
    end
  end

  test "POST mark_revised em arte inexistente retorna 404 e sem chave retorna 401" do
    post "/api/v1/ai/artes/0/mark_revised", headers: @auth_headers
    assert_equal 404, response.status

    arte = create_arte!(status: :change_requested)
    post "/api/v1/ai/artes/#{arte.id}/mark_revised", headers: { "Content-Type" => "application/json" }
    assert_equal 401, response.status
    assert arte.reload.change_requested?
  end

  test "GET com status=pending lista só as pending no período (D-07)" do
    create_arte!(status: :approved, title: "Aprovada")
    pendente = create_arte!(status: :pending, title: "Pendente")
    create_arte!(status: :change_requested, title: "Com pedido")
    hoje = Date.current.to_s

    get "/api/v1/ai/artes?status=pending&from=#{hoje}&to=#{hoje}&client_id=#{@client.id}", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal [ pendente.id ], response.parsed_body["data"].map { |a| a["id"] }
  end

  test "GET sem status continua listando só approved" do
    aprovada = create_arte!(status: :approved)
    create_arte!(status: :pending)
    hoje = Date.current.to_s

    get "/api/v1/ai/artes?from=#{hoje}&to=#{hoje}&client_id=#{@client.id}", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal [ aprovada.id ], response.parsed_body["data"].map { |a| a["id"] }
  end

  test "GET com status inválido retorna 400" do
    hoje = Date.current.to_s

    [ "status=zumbi", "status[]=pending", "status[a]=pending" ].each do |query|
      get "/api/v1/ai/artes?from=#{hoje}&to=#{hoje}&#{query}", headers: @auth_headers

      assert_equal 400, response.status, query
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
      assert_includes response.parsed_body.dig("errors", 0, "detail"), "pending, approved, change_requested, revised"
    end
  end

  private

  # Arte só com external_url (sem anexo) para o cliente do setup.
  def create_arte!(status:, **attrs)
    Arte.create!(
      {
        title:        "Arte de teste",
        scheduled_on: Date.current,
        platform:     :instagram,
        media_type:   :image,
        external_url: "https://example.com/#{SecureRandom.hex(4)}.jpg",
        client:       @client,
        status:       status
      }.merge(attrs)
    )
  end

  # Arte com arquivo anexado (sample.jpg) e sem external_url.
  def build_arte_with_file!(status:, **attrs)
    arte = @client.artes.new(
      {
        title: "Arte com arquivo", scheduled_on: Date.current, platform: :instagram,
        media_type: :image, status: status
      }.merge(attrs)
    )
    arte.media_file.attach(fixture_file_upload("sample.jpg", "image/jpeg"))
    arte.save!
    arte
  end

  # Divulgação agendada da arte (instância conectada do cliente, um grupo ativo e escolhido).
  def make_divulgacao!(arte)
    instance = @client.whatsapp_instance || @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected, groups_synced_at: Time.current
    )
    group = instance.whatsapp_groups.create!(
      remote_jid: "patch-#{SecureRandom.hex(3)}@g.us", subject: "Grupo", active: true, synced_at: Time.current
    )
    @client.divulgacoes.create!(
      arte: arte,
      scheduled_for: 3.days.from_now,
      divulgacao_grupos: [
        DivulgacaoGrupo.new(whatsapp_group: group, group_name: group.display_name, remote_jid: group.remote_jid)
      ]
    )
  end

  # Rejeição sem nenhum efeito: nem Arte, Blob, Attachment nem job. Sempre a forma de bloco
  # de assert_no_enqueued_jobs (lição CR-02 da fase 32).
  def assert_rejected_without_effects(&block)
    assert_no_difference [ "Arte.count", "ActiveStorage::Blob.count", "ActiveStorage::Attachment.count" ] do
      assert_no_enqueued_jobs(&block)
    end
  end

  def multipart_params(extra = {})
    {
      title:        "Arte IA multipart",
      scheduled_on: Date.current.to_s,
      platform:     "instagram",
      media_type:   "image",
      client_id:    @client.id
    }.merge(extra)
  end
end
