# frozen_string_literal: true

require "test_helper"

class Api::V1::Ai::ClientsControllerTest < ActionDispatch::IntegrationTest
  AI_API_KEY = "ak_test_#{SecureRandom.hex(8)}"

  setup do
    @original_ai_key = ENV["AI_API_KEY"]
    ENV["AI_API_KEY"] = AI_API_KEY
    Rack::Attack.cache.store.clear if defined?(Rack::Attack)
    @auth_headers = {
      "Authorization" => "Bearer #{AI_API_KEY}",
      "Content-Type"  => "application/json"
    }
    @client = Client.create!(name: "Cliente AI Summary Teste", password: "SenhaIA123!", active: true)
    @another_client = Client.create!(name: "Outro Cliente AI", password: "OutroAI123!", active: true)
  end

  teardown do
    ENV["AI_API_KEY"] = @original_ai_key
    # Chave do guard de 15 s do sync (compartilhada entre testes que usam o mesmo instance_name).
    [ @client, @another_client ].each { |c| Rails.cache.delete("wa_groups_sync_#{WhatsappInstance.evolution_name_for(c)}") }
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/ai/clients/:id/summary — APIAI-03
  # ---------------------------------------------------------------------------

  test "GET /summary sem autenticação retorna 401" do
    get "/api/v1/ai/clients/#{@client.id}/summary",
        headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
  end

  test "GET /summary cliente inexistente retorna 404" do
    get "/api/v1/ai/clients/0/summary", headers: @auth_headers

    assert_equal 404, response.status
    body = response.parsed_body
    assert_equal "not_found", body.dig("errors", 0, "code"),
                 "Esperado code='not_found', mas foi: #{body.dig('errors', 0, 'code').inspect}"
  end

  test "GET /summary retorna 200 com campos corretos" do
    Arte.create!(
      title:        "Arte Summary 1",
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/s1.jpg",
      client:       @client,
      status:       :approved
    )
    Arte.create!(
      title:        "Arte Summary 2",
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/s2.jpg",
      client:       @client,
      status:       :pending
    )

    get "/api/v1/ai/clients/#{@client.id}/summary", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    data = body["data"]
    assert data.key?("total"),                  "Esperado campo 'total' no data"
    assert data.key?("approved_count"),         "Esperado campo 'approved_count' no data"
    assert data.key?("pending_count"),          "Esperado campo 'pending_count' no data"
    assert data.key?("change_requested_count"), "Esperado campo 'change_requested_count' no data"
    assert data.key?("revised_count"),          "Esperado campo 'revised_count' no data"
    assert_equal [], body["errors"],
                 "Esperado errors vazio, mas foi: #{body['errors'].inspect}"
  end

  test "GET /summary counts são corretos" do
    2.times do |i|
      arte = Arte.create!(
        title:        "Arte Approved #{i}",
        scheduled_on: Date.current,
        platform:     :instagram,
        media_type:   :image,
        external_url: "https://example.com/approved-#{i}.jpg",
        client:       @client
      )
      arte.update!(status: :approved)
    end

    Arte.create!(
      title:        "Arte Pending",
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/pending.jpg",
      client:       @client
      # status default: :pending
    )

    get "/api/v1/ai/clients/#{@client.id}/summary", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    data = body["data"]
    assert_equal 3, data["total"],          "Esperado total=3, mas foi: #{data['total']}"
    assert_equal 2, data["approved_count"], "Esperado approved_count=2, mas foi: #{data['approved_count']}"
    assert_equal 1, data["pending_count"],  "Esperado pending_count=1, mas foi: #{data['pending_count']}"
  end

  test "GET /summary não inclui artes de outro cliente" do
    Arte.create!(
      title:        "Arte do Cliente Principal",
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/principal.jpg",
      client:       @client,
      status:       :approved
    )

    # Criar artes para @another_client — não devem aparecer no summary de @client
    3.times do |i|
      Arte.create!(
        title:        "Arte Outro Cliente #{i}",
        scheduled_on: Date.current,
        platform:     :instagram,
        media_type:   :image,
        external_url: "https://example.com/outro-#{i}.jpg",
        client:       @another_client,
        status:       :approved
      )
    end

    get "/api/v1/ai/clients/#{@client.id}/summary", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    data = body["data"]
    assert_equal 1, data["total"],
                 "Esperado total=1 (somente artes de @client), mas foi: #{data['total']}"
  end

  # ---------------------------------------------------------------------------
  # GET /api/v1/ai/clients/:id/whatsapp_groups — fase 32 (D-06, D-13)
  # ---------------------------------------------------------------------------

  test "GET /whatsapp_groups sem autenticação retorna 401" do
    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups",
        headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
    assert_equal "unauthorized", response.parsed_body.dig("errors", 0, "code")
  end

  test "GET /whatsapp_groups cliente inexistente retorna 404 not_found" do
    get "/api/v1/ai/clients/0/whatsapp_groups", headers: @auth_headers

    assert_equal 404, response.status
    assert_equal "not_found", response.parsed_body.dig("errors", 0, "code")
  end

  test "GET /whatsapp_groups devolve só os grupos ativos com as chaves exatas" do
    instance = build_instance_with_groups!(@client, [
      { remote_jid: "ativo-1@g.us", subject: "Grupo Ativo Um" },
      { remote_jid: "ativo-2@g.us", subject: "Grupo Ativo Dois" },
      { remote_jid: "inativo@g.us", subject: "Grupo Inativo", active: false }
    ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal [], body["errors"]
    assert_equal 2, body["data"].size
    assert_equal %w[display_name id remote_jid selected], body["data"].flat_map(&:keys).uniq.sort
    assert_equal instance.whatsapp_groups.where(active: true).pluck(:id).sort, body["data"].map { |g| g["id"] }.sort
    assert_not_includes body["data"].map { |g| g["remote_jid"] }, "inativo@g.us"
  end

  test "GET /whatsapp_groups ordena por subject crescente, nulos por último, depois remote_jid" do
    build_instance_with_groups!(@client, [
      { remote_jid: "z-nulo@g.us", subject: nil },
      { remote_jid: "b@g.us", subject: "Beta" },
      { remote_jid: "a2@g.us", subject: "Alfa" },
      { remote_jid: "a1@g.us", subject: "Alfa" },
      { remote_jid: "a-nulo@g.us", subject: nil }
    ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal %w[a1@g.us a2@g.us b@g.us a-nulo@g.us z-nulo@g.us],
                 response.parsed_body["data"].map { |g| g["remote_jid"] }
  end

  test "GET /whatsapp_groups usa o rótulo de fallback quando subject é nulo" do
    build_instance_with_groups!(@client, [ { remote_jid: "sem-nome-123456@g.us", subject: nil } ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    display_name = response.parsed_body.dig("data", 0, "display_name")
    assert display_name.start_with?("Grupo sem nome ("),
           "Esperado fallback 'Grupo sem nome (', mas foi: #{display_name.inspect}"
  end

  test "GET /whatsapp_groups cliente sem instância retorna 200 com lista vazia" do
    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal [], body["data"]
    assert_equal 0, body.dig("meta", "pagination", "total_count")
  end

  test "GET /whatsapp_groups nunca lista grupos de outro cliente" do
    build_instance_with_groups!(@client, [ { remote_jid: "meu@g.us", subject: "Meu Grupo" } ])
    build_instance_with_groups!(@another_client, [ { remote_jid: "alheio@g.us", subject: "Grupo Alheio" } ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal [ "meu@g.us" ], response.parsed_body["data"].map { |g| g["remote_jid"] }
  end

  test "GET /whatsapp_groups isola clientes-irmãos que compartilham o instance_name (fase 31)" do
    shared_name = "divulgacoes_client_sibling_#{SecureRandom.hex(4)}"
    build_instance_with_groups!(@client, [ { remote_jid: "irmao-a@g.us", subject: "Grupo do Irmão A" } ],
                                instance_name: shared_name)
    build_instance_with_groups!(@another_client, [ { remote_jid: "irmao-b@g.us", subject: "Grupo do Irmão B" } ],
                                instance_name: shared_name)
    assert_equal @client.whatsapp_instance.instance_name, @another_client.whatsapp_instance.instance_name

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers
    assert_equal [ "irmao-a@g.us" ], response.parsed_body["data"].map { |g| g["remote_jid"] }

    get "/api/v1/ai/clients/#{@another_client.id}/whatsapp_groups", headers: @auth_headers
    assert_equal [ "irmao-b@g.us" ], response.parsed_body["data"].map { |g| g["remote_jid"] }
  end

  test "GET /whatsapp_groups pagina com per_page e limita a 100" do
    build_instance_with_groups!(@client, (1..5).map { |i| { remote_jid: format("pag-%02d@g.us", i), subject: format("Grupo %02d", i) } })

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { per_page: 2 }, headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal 2, body["data"].size
    assert_equal 5, body.dig("meta", "pagination", "total_count")
    assert_equal 3, body.dig("meta", "pagination", "total_pages")
    assert_equal 2, body.dig("meta", "pagination", "per_page")

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { per_page: 500 }, headers: @auth_headers

    assert_equal 200, response.status
    assert_equal 100, response.parsed_body.dig("meta", "pagination", "per_page")
  end

  test "GET /whatsapp_groups com page invalida retorna 400 bad_request e nunca 500" do
    build_instance_with_groups!(@client, [ { remote_jid: "pg-01@g.us", subject: "Grupo 01" } ])

    %w[abc 0 -1].each do |page|
      get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { page: page }, headers: @auth_headers

      assert_equal 400, response.status, "page=#{page}"
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    end
  end

  test "GET /whatsapp_groups com pagina fora do intervalo continua 404 page_out_of_range" do
    build_instance_with_groups!(@client, [ { remote_jid: "pg-02@g.us", subject: "Grupo 02" } ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { page: 99 }, headers: @auth_headers

    assert_equal 404, response.status
    assert_equal "page_out_of_range", response.parsed_body.dig("errors", 0, "code")
  end

  # ---------------------------------------------------------------------------
  # PATCH /api/v1/ai/clients/:id/whatsapp_groups/:group_id — fase 34 (D-10, D-11)
  # ---------------------------------------------------------------------------

  test "PATCH /whatsapp_groups/:group_id sem autenticação retorna 401" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "p-auth@g.us", subject: "Auth" } ])
    group = instance.whatsapp_groups.first

    patch "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/#{group.id}",
          params: { selected: false }.to_json, headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
    assert group.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id com selected false desmarca e true volta a marcar" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "p-1@g.us", subject: "Um" } ])
    group = instance.whatsapp_groups.first
    assert group.selected, "default do banco e true"

    patch_group(@client, group.id, { selected: false })

    assert_equal 200, response.status
    data = response.parsed_body["data"]
    assert_equal({ "id" => group.id, "remote_jid" => "p-1@g.us", "display_name" => "Um", "selected" => false }, data)
    assert_equal false, group.reload.selected

    patch_group(@client, group.id, { selected: true })

    assert_equal 200, response.status
    assert_equal true, response.parsed_body.dig("data", "selected")
    assert group.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id aceita selected como texto true/false" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "p-txt@g.us", subject: "Texto" } ])
    group = instance.whatsapp_groups.first

    patch_group(@client, group.id, { selected: "false" })
    assert_equal 200, response.status
    assert_equal false, group.reload.selected

    patch_group(@client, group.id, { selected: "true" })
    assert_equal 200, response.status
    assert group.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id de grupo de outro cliente retorna 404 e o grupo do outro não muda" do
    build_instance_with_groups!(@client, [ { remote_jid: "meu-p@g.us", subject: "Meu" } ])
    outro = build_instance_with_groups!(@another_client, [ { remote_jid: "alheio-p@g.us", subject: "Alheio" } ]).whatsapp_groups.first

    patch_group(@client, outro.id, { selected: false })

    assert_equal 404, response.status
    assert_equal "not_found", response.parsed_body.dig("errors", 0, "code")
    assert outro.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id nao cruza clientes-irmaos que compartilham o instance_name" do
    shared_name = "selecao_sibling_#{SecureRandom.hex(4)}"
    build_instance_with_groups!(@client, [ { remote_jid: "irm-a@g.us", subject: "A" } ], instance_name: shared_name)
    irmao = build_instance_with_groups!(@another_client, [ { remote_jid: "irm-b@g.us", subject: "B" } ], instance_name: shared_name)
             .whatsapp_groups.first

    patch_group(@client, irmao.id, { selected: false })

    assert_equal 404, response.status
    assert irmao.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id de grupo inativo retorna 404 e nada muda" do
    inativo = build_instance_with_groups!(@client, [ { remote_jid: "p-in@g.us", subject: "Inativo", active: false } ])
              .whatsapp_groups.first

    patch_group(@client, inativo.id, { selected: false })

    assert_equal 404, response.status
    assert inativo.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id de grupo desativado pelo sync no meio da chamada retorna 404 e nao 500 (WR-03)" do
    group = build_instance_with_groups!(@client, [ { remote_jid: "p-race@g.us", subject: "Race", selected: false } ])
            .whatsapp_groups.first
    # O sync (outra conexao) desativa o grupo logo depois da consulta que o trava e confere.
    desativou = false
    assinatura = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      next if desativou || !payload[:sql].include?("FOR UPDATE")
      desativou = true
      WhatsappGroup.where(id: group.id).update_all(active: false)
    end

    begin
      patch_group(@client, group.id, { selected: true })
    ensure
      ActiveSupport::Notifications.unsubscribe(assinatura)
    end

    assert desativou, "o hook de corrida nao disparou"
    assert_equal 404, response.status
    assert_equal "not_found", response.parsed_body.dig("errors", 0, "code")
    assert_not group.reload.selected, "a marcacao precisa ser desfeita"
  end

  test "PATCH /whatsapp_groups/:group_id com group_id inexistente ou não numérico retorna 404" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "p-12@g.us", subject: "Doze" } ])
    group = instance.whatsapp_groups.first

    patch_group(@client, 0, { selected: false })
    assert_equal 404, response.status

    # "<id>abc" nao pode virar o grupo <id> pelo cast.
    patch "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/#{group.id}abc",
          params: { selected: false }.to_json, headers: @auth_headers
    assert_equal 404, response.status
    assert group.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id com selected inválido ou ausente retorna 400" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "p-400@g.us", subject: "Quatrocentos" } ])
    group = instance.whatsapp_groups.first

    [ { selected: "sim" }, { selected: 1 }, { selected: [ true ] }, { selected: nil }, {} ].each do |body|
      patch_group(@client, group.id, body)

      assert_equal 400, response.status, body.inspect
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    end
    assert group.reload.selected
  end

  test "PATCH /whatsapp_groups/:group_id de cliente sem instância ou inexistente retorna 404" do
    patch_group(@client, 1, { selected: false })
    assert_equal 404, response.status

    patch "/api/v1/ai/clients/0/whatsapp_groups/1", params: { selected: false }.to_json, headers: @auth_headers
    assert_equal 404, response.status
  end

  # --- GET com filtro selected (fase 34, D-11) -------------------------------------

  test "GET /whatsapp_groups sem selected lista só os ativos escolhidos" do
    build_instance_with_groups!(@client, [
      { remote_jid: "s-1@g.us", subject: "Escolhido" },
      { remote_jid: "s-2@g.us", subject: "Desmarcado", selected: false },
      { remote_jid: "s-3@g.us", subject: "Inativo", active: false }
    ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal [ "s-1@g.us" ], response.parsed_body["data"].map { |g| g["remote_jid"] }
    assert_equal [ true ], response.parsed_body["data"].map { |g| g["selected"] }
  end

  test "GET /whatsapp_groups?selected=false lista só os desmarcados ativos e selected=all lista os dois" do
    build_instance_with_groups!(@client, [
      { remote_jid: "s-1@g.us", subject: "Escolhido" },
      { remote_jid: "s-2@g.us", subject: "Desmarcado", selected: false },
      { remote_jid: "s-3@g.us", subject: "Inativo", active: false, selected: false }
    ])

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { selected: "false" }, headers: @auth_headers
    assert_equal 200, response.status
    assert_equal [ "s-2@g.us" ], response.parsed_body["data"].map { |g| g["remote_jid"] }
    assert_equal [ false ], response.parsed_body["data"].map { |g| g["selected"] }

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: { selected: "all" }, headers: @auth_headers
    assert_equal 200, response.status
    # Ordem por nome: "Desmarcado" antes de "Escolhido".
    assert_equal [ [ "s-2@g.us", false ], [ "s-1@g.us", true ] ],
                 response.parsed_body["data"].map { |g| [ g["remote_jid"], g["selected"] ] }
  end

  test "GET /whatsapp_groups com selected inválido retorna 400" do
    build_instance_with_groups!(@client, [ { remote_jid: "s-4@g.us", subject: "Quatro" } ])

    [ { selected: "abc" }, { selected: "" }, { "selected[]" => "true" }, { "selected[a]" => "true" } ].each do |params|
      get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", params: params, headers: @auth_headers

      assert_equal 400, response.status, params.inspect
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    end
  end

  # --- PATCH em lote (fase 34, D-11) --------------------------------------------------

  test "PATCH /whatsapp_groups em lote sem autenticação retorna 401" do
    patch "/api/v1/ai/clients/#{@client.id}/whatsapp_groups",
          params: { selected_ids: [ 1 ] }.to_json, headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
  end

  test "PATCH /whatsapp_groups em lote marca e desmarca na mesma chamada" do
    instance = build_instance_with_groups!(@client, [
      { remote_jid: "l-a@g.us", subject: "A", selected: false },
      { remote_jid: "l-b@g.us", subject: "B", selected: true },
      { remote_jid: "l-c@g.us", subject: "C", selected: true }
    ])
    a, b, c = instance.whatsapp_groups.order(:subject).to_a

    patch_batch(@client, selected_ids: [ a.id ], unselected_ids: [ b.id ])

    assert_equal 200, response.status
    assert_equal [ [ a.id, true ], [ b.id, false ] ], response.parsed_body["data"].map { |g| [ g["id"], g["selected"] ] }
    assert a.reload.selected
    assert_not b.reload.selected
    assert c.reload.selected, "grupo fora do lote nao muda"
  end

  test "PATCH /whatsapp_groups em lote com um id de outro cliente retorna 404 e nenhum grupo muda" do
    meu = build_instance_with_groups!(@client, [ { remote_jid: "l-meu@g.us", subject: "Meu" } ]).whatsapp_groups.first
    alheio = build_instance_with_groups!(@another_client, [ { remote_jid: "l-alheio@g.us", subject: "Alheio" } ]).whatsapp_groups.first

    patch_batch(@client, unselected_ids: [ meu.id, alheio.id ])

    assert_equal 404, response.status
    assert_equal "not_found", response.parsed_body.dig("errors", 0, "code")
    assert meu.reload.selected, "tudo ou nada"
    assert alheio.reload.selected
  end

  test "PATCH /whatsapp_groups em lote com grupo inativo retorna 404 e nada muda" do
    instance = build_instance_with_groups!(@client, [
      { remote_jid: "l-ok@g.us", subject: "Ok" },
      { remote_jid: "l-in@g.us", subject: "Inativo", active: false }
    ])
    ok, inativo = instance.whatsapp_groups.order(:subject).to_a.then { |gs| [ gs.find { |g| g.active }, gs.find { |g| !g.active } ] }

    patch_batch(@client, unselected_ids: [ ok.id, inativo.id ])

    assert_equal 404, response.status
    assert ok.reload.selected
  end

  test "PATCH /whatsapp_groups em lote valida o corpo com 400" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "l-v@g.us", subject: "V" } ])
    g = instance.whatsapp_groups.first

    {
      "id nao numerico"            => { selected_ids: [ g.id, "12abc" ] },
      "id aninhado"                => { unselected_ids: [ [ g.id ] ] },
      "listas vazias"              => { selected_ids: [], unselected_ids: [] },
      "listas ausentes"            => {},
      "escalar no lugar da lista"  => { selected_ids: g.id },
      "id nas duas listas"         => { selected_ids: [ g.id ], unselected_ids: [ g.id ] },
      "mais de 500 ids"            => { selected_ids: (1..501).to_a }
    }.each do |rotulo, body|
      patch_batch(@client, **body)

      assert_equal 400, response.status, rotulo
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code"), rotulo
    end
    assert g.reload.selected
  end

  test "PATCH /whatsapp_groups em lote com uma lista malformada e a outra valida e 400 e nao aplica so a parte valida (WR-02)" do
    instance = build_instance_with_groups!(@client, [
      { remote_jid: "l-m1@g.us", subject: "M1", selected: false },
      { remote_jid: "l-m2@g.us", subject: "M2", selected: true }
    ])
    m1, m2 = instance.whatsapp_groups.order(:subject).to_a

    {
      "escalar na lista de marcar"      => { selected_ids: m1.id.to_s, unselected_ids: [ m2.id ] },
      "escalar na lista de desmarcar"   => { selected_ids: [ m1.id ], unselected_ids: m2.id },
      "objeto no lugar da lista"        => { selected_ids: { "0" => m1.id }, unselected_ids: [ m2.id ] },
      "item objeto dentro da lista"     => { selected_ids: [ m1.id, { "a" => 1 } ], unselected_ids: [ m2.id ] },
      "item lista dentro da lista"      => { selected_ids: [ m1.id ], unselected_ids: [ [ m2.id ] ] },
      "item booleano dentro da lista"   => { unselected_ids: [ m2.id, true ] }
    }.each do |rotulo, body|
      patch_batch(@client, **body)

      assert_equal 400, response.status, rotulo
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code"), rotulo
      assert_not m1.reload.selected, "#{rotulo}: m1 nao pode ser marcado"
      assert m2.reload.selected, "#{rotulo}: m2 nao pode ser desmarcado"
    end
  end

  test "PATCH /whatsapp_groups em lote aceita null como lista ausente quando a outra e valida (WR-02)" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "l-n@g.us", subject: "N", selected: false } ])
    g = instance.whatsapp_groups.first

    patch_batch(@client, selected_ids: [ g.id ], unselected_ids: nil)

    assert_equal 200, response.status
    assert g.reload.selected
  end

  test "PATCH /whatsapp_groups em lote aceita exatamente 500 ids numéricos validados contra o escopo" do
    patch_batch(@client, selected_ids: (1..500).to_a)

    # Sem instancia: o limite nao e atingido, o cliente nao tem grupos -> 404.
    assert_equal 404, response.status
  end

  test "PATCH /whatsapp_groups em lote de cliente sem instância ou inexistente retorna 404" do
    patch_batch(@client, selected_ids: [ 1 ])
    assert_equal 404, response.status

    patch "/api/v1/ai/clients/0/whatsapp_groups", params: { selected_ids: [ 1 ] }.to_json, headers: @auth_headers
    assert_equal 404, response.status
  end

  # --- POST /whatsapp_groups/sync (fase 34, D-11, D-13) ---------------------------------

  test "POST /whatsapp_groups/sync sem autenticação retorna 401" do
    post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: { "Content-Type" => "application/json" }

    assert_equal 401, response.status
  end

  test "POST /whatsapp_groups/sync de cliente inexistente retorna 404" do
    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/0/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 404, response.status
  end

  test "POST /whatsapp_groups/sync com instância conectada enfileira o job e responde 202 com o estado" do
    instance = build_instance_with_groups!(@client, [])
    Rails.cache.delete("wa_groups_sync_#{instance.instance_name}")

    assert_enqueued_with(job: Whatsapp::SyncGroupsJob, args: [ instance ]) do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 202, response.status
    assert_equal [], response.parsed_body["errors"]
    assert_equal %w[error synced_at syncing], response.parsed_body["data"].keys.sort
    assert_equal true, response.parsed_body.dig("data", "syncing")
    assert instance.reload.groups_sync_syncing?
  end

  test "POST /whatsapp_groups/sync com a própria instância já syncing retorna 409 sem enfileirar" do
    instance = build_instance_with_groups!(@client, [])
    instance.update!(groups_sync_state: :syncing)
    Rails.cache.delete("wa_groups_sync_#{instance.instance_name}")

    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 409, response.status
    assert_equal "sync_in_progress", response.parsed_body.dig("errors", 0, "code")
    assert_nil response.parsed_body["data"]
  end

  test "POST /whatsapp_groups/sync com uma irmã (mesmo instance_name, outro cliente) syncing retorna 409 sem enfileirar" do
    nome = WhatsappInstance.evolution_name_for(@client)
    instance = build_instance_with_groups!(@client, [], instance_name: nome)
    irma = build_instance_with_groups!(@another_client, [], instance_name: nome)
    irma.update!(groups_sync_state: :syncing)
    Rails.cache.delete("wa_groups_sync_#{nome}")

    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 409, response.status
    assert_equal "sync_in_progress", response.parsed_body.dig("errors", 0, "code")
    assert instance.reload.groups_sync_idle?
  end

  test "POST /whatsapp_groups/sync repetido dentro de 15 s retorna 409 e enfileira só um job" do
    instance = build_instance_with_groups!(@client, [])
    Rails.cache.delete("wa_groups_sync_#{instance.instance_name}")

    post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    assert_equal 202, response.status
    # Libera o gate de estado: so a chave de cache de 15 s barra o segundo pedido.
    instance.update!(groups_sync_state: :idle)

    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 409, response.status
  end

  test "POST /whatsapp_groups/sync com instância desconectada retorna 422 sem enfileirar e sem mudar o estado" do
    instance = @client.create_whatsapp_instance!(
      instance_name:    WhatsappInstance.evolution_name_for(@client),
      connection_state: :disconnected
    )

    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 422, response.status
    error = response.parsed_body["errors"].first
    assert_equal "validation_error", error["code"]
    assert_equal "base", error["field"]
    assert instance.reload.groups_sync_idle?
  end

  test "POST /whatsapp_groups/sync de cliente sem instância retorna 422 sem enfileirar" do
    assert_nil @client.whatsapp_instance

    assert_no_enqueued_jobs do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 422, response.status
    assert_equal "validation_error", response.parsed_body.dig("errors", 0, "code")
  end

  test "POST /whatsapp_groups/sync com falha ao enfileirar retorna 503 e volta o estado para idle" do
    instance = build_instance_with_groups!(@client, [])
    Rails.cache.delete("wa_groups_sync_#{instance.instance_name}")

    Whatsapp::SyncGroupsJob.stub(:perform_later, ->(*) { raise "fila indisponível" }) do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end

    assert_equal 503, response.status
    assert_equal "enqueue_failed", response.parsed_body.dig("errors", 0, "code")
    assert instance.reload.groups_sync_idle?, "o estado nao pode ficar preso em syncing"

    # Sem estado preso nem chave de cache, um novo pedido passa.
    assert_enqueued_with(job: Whatsapp::SyncGroupsJob) do
      post "/api/v1/ai/clients/#{@client.id}/whatsapp_groups/sync", headers: @auth_headers
    end
    assert_equal 202, response.status
  end

  test "GET /whatsapp_groups traz meta.sync com exatamente syncing, synced_at e error" do
    instance = build_instance_with_groups!(@client, [ { remote_jid: "m-1@g.us", subject: "Um" } ])
    instance.update!(groups_sync_state: :sync_error, groups_sync_error: "transient")

    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    sync = response.parsed_body.dig("meta", "sync")
    assert_equal %w[error synced_at syncing], sync.keys.sort
    assert_equal false, sync["syncing"]
    assert_equal "transient", sync["error"]
    assert_equal instance.groups_synced_at.iso8601, sync["synced_at"]
    assert response.parsed_body["meta"].key?("pagination")
  end

  test "GET /whatsapp_groups de cliente sem instância traz meta.sync com os defaults" do
    get "/api/v1/ai/clients/#{@client.id}/whatsapp_groups", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal({ "syncing" => false, "synced_at" => nil, "error" => nil }, response.parsed_body.dig("meta", "sync"))
  end

  private

  def patch_batch(client, **body)
    patch "/api/v1/ai/clients/#{client.id}/whatsapp_groups", params: body.to_json, headers: @auth_headers
  end

  def patch_group(client, group_id, body)
    patch "/api/v1/ai/clients/#{client.id}/whatsapp_groups/#{group_id}", params: body.to_json, headers: @auth_headers
  end

  # Cria a instância do cliente (conectada) com os grupos dados; active: true por padrão.
  def build_instance_with_groups!(client, groups, instance_name: WhatsappInstance.evolution_name_for(client))
    instance = client.create_whatsapp_instance!(
      instance_name:    instance_name,
      connection_state: :connected,
      groups_synced_at: Time.current
    )
    groups.each do |attrs|
      instance.whatsapp_groups.create!({ active: true, synced_at: Time.current }.merge(attrs))
    end
    instance
  end
end
