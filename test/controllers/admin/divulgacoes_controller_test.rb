require "test_helper"

class Admin::DivulgacoesControllerTest < ActionDispatch::IntegrationTest
  ADMIN_EMAIL    = "admin_divulgacoes@calendario-divulgacoes.example"
  ADMIN_PASSWORD = ENV.fetch("ADMIN_PASSWORD", "SenhaSegura123!")

  setup do
    @admin = User.find_or_create_by!(email_address: ADMIN_EMAIL) do |u|
      u.password = ADMIN_PASSWORD
      u.password_confirmation = ADMIN_PASSWORD
    end
    sign_in_as(@admin)

    @client = Client.create!(
      name: "Divulgacoes Controller Test",
      password: "senha1234",
      password_confirmation: "senha1234"
    )
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected,
      groups_synced_at: Time.current
    )
    @g1 = @instance.whatsapp_groups.create!(remote_jid: "g1@g.us", subject: "Grupo Um",  active: true, synced_at: Time.current)
    @g2 = @instance.whatsapp_groups.create!(remote_jid: "g2@g.us", subject: "Grupo Dois", active: true, synced_at: Time.current)

    @arte = @client.artes.new(
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      status:       :approved,
      title:        "Arte Aprovada"
    )
    @arte.media_file.attach(fixture_file_upload("sample.jpg", "image/jpeg"))
    @arte.save!
  end

  # --- happy path (Task 2 / DIVU-01, DIVU-09) ---------------------------

  test "POST create agenda uma divulgacao com uma linha pendente por grupo e redireciona pro show" do
    assert_difference("Divulgacao.count", 1) do
      assert_difference("DivulgacaoGrupo.count", 2) do
        post admin_client_divulgacoes_path(@client), params: {
          divulgacao: {
            arte_id:            @arte.id,
            whatsapp_group_ids: [ @g1.id, @g2.id ],
            scheduled_for:      3.days.from_now.strftime("%Y-%m-%dT%H:%M")
          }
        }
      end
    end

    divulgacao = Divulgacao.last
    assert_redirected_to admin_client_divulgacao_path(@client, divulgacao)
    assert_equal @client.id, divulgacao.client_id
    assert_equal @arte.id,   divulgacao.arte_id
    assert_equal "agendada", divulgacao.status
    assert_equal [ "pendente" ], divulgacao.divulgacao_grupos.pluck(:status).uniq
    assert_equal [ "Grupo Dois", "Grupo Um" ], divulgacao.divulgacao_grupos.pluck(:group_name).sort
    assert_equal [ "g1@g.us", "g2@g.us" ], divulgacao.divulgacao_grupos.pluck(:remote_jid).sort
  end

  # --- motor de envio (fase 29-01, ENVIO-01) ----------------------------

  test "POST create enfileira Divulgacoes::DispatchJob agendado para scheduled_for" do
    param     = 3.days.from_now.strftime("%Y-%m-%dT%H:%M")
    scheduled = Time.zone.parse(param)

    assert_enqueued_with(job: Divulgacoes::DispatchJob, at: scheduled) do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: {
          arte_id:            @arte.id,
          whatsapp_group_ids: [ @g1.id ],
          scheduled_for:      param
        }
      }
    end
  end

  # --- cross-client isolation A×B (Task 3 / SEG-01, SEG-02) -------------

  # Constroi o cliente B com sua propria instancia + grupo + arte aprovada. O
  # segredo de B tem strings distintas para o refute_includes provar que a
  # re-renderizacao do form de A nao vaza nada de B.
  def build_client_b
    client_b = Client.create!(name: "Divulgacoes Cliente B", password: "senha1234", password_confirmation: "senha1234")
    instance_b = client_b.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(client_b),
      connection_state: :connected,
      groups_synced_at: Time.current
    )
    group_b = instance_b.whatsapp_groups.create!(remote_jid: "segredo-b@g.us", subject: "Segredo do B", active: true, synced_at: Time.current)
    arte_b = client_b.artes.new(scheduled_on: Date.current, platform: :instagram, media_type: :image, status: :approved, title: "Arte Secreta do B")
    arte_b.media_file.attach(fixture_file_upload("sample.jpg", "image/jpeg"))
    arte_b.save!
    [ client_b, group_b, arte_b ]
  end

  test "arte de OUTRO cliente pela URL de divulgacoes do cliente A -- re-render :new, zero linhas, sem vazar dados de B" do
    _client_b, group_b, arte_b = build_client_b

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: arte_b.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: 3.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      }
    end

    assert_response :unprocessable_entity
    refute_includes response.body, arte_b.title
    refute_includes response.body, group_b.subject
    refute_includes response.body, group_b.remote_jid
  end

  test "id de grupo de OUTRO cliente no array pela URL de A -- re-render :new, zero linhas, sem vazar dados de B" do
    _client_b, group_b, _arte_b = build_client_b

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id, group_b.id ], scheduled_for: 3.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      }
    end

    assert_response :unprocessable_entity
    refute_includes response.body, group_b.subject
    refute_includes response.body, group_b.remote_jid
  end

  test "id de grupo INATIVO do proprio cliente A -- re-render :new, zero linhas, flash Selecao invalida" do
    inactive = @instance.whatsapp_groups.create!(remote_jid: "inativo-a@g.us", subject: "Grupo Inativo A", active: false, synced_at: Time.current)

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id, inactive.id ], scheduled_for: 3.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      }
    end

    assert_response :unprocessable_entity
    assert_match "Seleção inválida", flash[:alert]
  end

  test "grupo DESMARCADO (selected false) do proprio cliente -- re-render :new, zero linhas, zero jobs, flash Selecao invalida" do
    desmarcado = @instance.whatsapp_groups.create!(remote_jid: "desmarcado@g.us", subject: "Grupo Desmarcado", active: true, selected: false, synced_at: Time.current)

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      assert_no_enqueued_jobs do
        post admin_client_divulgacoes_path(@client), params: {
          divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id, desmarcado.id ], scheduled_for: future_param }
        }
      end
    end

    assert_response :unprocessable_entity
    assert_match "Seleção inválida", flash[:alert]
    assert_match "não está liberado para divulgação", flash[:alert]
  end

  test "WR-01: edicao concorrente que devolve a arte a pending entre a busca e o save -- 422, zero linhas, zero jobs" do
    # Logo depois da busca da arte (approved) e antes do lock, outro processo (o PATCH da API de IA)
    # troca a legenda e grava pending. O lock! recarrega a arte, a validacao a ve pending e recusa.
    editou = false
    assinatura = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      next if editou || payload[:sql] !~ /FROM "artes" WHERE "artes"."client_id" = .* "artes"."id" = /
      editou = true
      Arte.where(id: @arte.id).update_all(status: Arte.statuses.fetch("pending"), caption: "Legenda nova nao aprovada")
    end

    begin
      assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
        assert_no_enqueued_jobs do
          post admin_client_divulgacoes_path(@client), params: {
            divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
          }
        end
      end
    ensure
      ActiveSupport::Notifications.unsubscribe(assinatura)
    end

    assert editou, "o hook de corrida nao disparou: a consulta da arte mudou de forma"
    assert_response :unprocessable_entity
    # A arte recarregada esta pending: o form recarregado nao tem mais nenhuma arte aprovada.
    assert response.body.include?("Nenhuma arte aprovada"), "esperado o estado vazio de artes aprovadas"
  end

  test "GET new lista só grupos ativos e escolhidos" do
    @instance.whatsapp_groups.create!(remote_jid: "fora@g.us", subject: "Grupo Fora", active: true, selected: false, synced_at: Time.current)

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_includes response.body, "Grupo Um"
    assert_includes response.body, "Grupo Dois"
    assert_not_includes response.body, "Grupo Fora"
    assert_equal 2, response.body.scan('name="divulgacao[whatsapp_group_ids][]"').size
  end

  test "GET new com grupos ativos todos desmarcados mostra o estado vazio com link e submit desabilitado" do
    @instance.whatsapp_groups.update_all(selected: false)

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_includes response.body, "Nenhum grupo escolhido para divulgação."
    assert_select "a[href=?]", admin_client_whatsapp_groups_path(@client), text: "Escolher grupos"
    assert_select "input[type=submit][value='Agendar divulgação'][disabled]"
    assert_equal 0, response.body.scan('name="divulgacao[whatsapp_group_ids][]"').size
  end

  test "nenhum grupo marcado (chave ausente) -- re-render :new, zero linhas, mensagem selecione ao menos um grupo" do
    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, scheduled_for: 3.days.from_now.strftime("%Y-%m-%dT%H:%M") }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "Selecione ao menos um grupo"
  end

  # --- CR-02 (28-REVIEW): param shapes malformados nao podem estourar 500 -----

  test "CR-02: whatsapp_group_ids Hash-shaped (em vez de Array) -- 422 tratado, nunca 500" do
    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: { "foo" => "1" }, scheduled_for: future_param }
      }
    end

    # strong params descarta o Hash (permit de array so aceita Array) -> gids
    # vira [] -> cai na validacao normal "ao menos um grupo", nao no rescue.
    assert_response :unprocessable_entity
    assert_includes response.body, "Selecione ao menos um grupo"
  end

  test "CR-02: arte_id Array-shaped (em vez de escalar) -- 422 tratado via rescue RecordNotFound, nunca 500" do
    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: [ @arte.id.to_s, @arte.id.to_s ], whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
      }
    end

    # strong params descarta o Array (permit escalar so aceita tipos escalares)
    # -> arte_id vira nil -> .find(nil) levanta RecordNotFound -> rescue.
    assert_response :unprocessable_entity
    assert_match "Seleção inválida", flash[:alert]
  end

  # --- WR-01 (28-REVIEW): rescue RecordNotFound preserva o que ja resolvia ----

  test "WR-01: rescue RecordNotFound preserva scheduled_for bruto e os grupos que ainda resolvem" do
    _client_b, group_b, _arte_b = build_client_b

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id, group_b.id ], scheduled_for: "2026-09-20T15:30" }
      }
    end

    assert_response :unprocessable_entity
    assert_match "Seleção inválida", flash[:alert]
    # scheduled_for bruto sobrevive ao re-render (antes do fix: form em branco)
    assert_includes response.body, "2026-09-20T15:30"
    # @g1 (valido, do proprio cliente) continua marcado; group_b (de outro
    # cliente, causou o RecordNotFound) nao aparece de jeito nenhum na resposta.
    assert_select "input[type=checkbox][name='divulgacao[whatsapp_group_ids][]'][value='#{@g1.id}'][checked]"
    refute_includes response.body, group_b.subject
    refute_includes response.body, group_b.remote_jid
  end

  test "WR-01 (residual): rescue RecordNotFound preserva a arte selecionada quando so o grupo falha em resolver" do
    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ 999_999 ], scheduled_for: "2026-09-20T15:30" }
      }
    end

    assert_response :unprocessable_entity
    assert_match "Seleção inválida", flash[:alert]
    # a arte, ja resolvida com sucesso antes do RecordNotFound do grupo, precisa
    # continuar SELECIONADA no <select> re-renderizado -- nao basta listar como
    # <option>, o admin nao deveria ter que re-escolher uma arte que ja era valida.
    assert_select "select[name='divulgacao[arte_id]'] option[value='#{@arte.id}'][selected]"
  end

  # --- Task 2: datetime-local -> Time.zone round-trip (DIVU-05) --------

  test "scheduled_for cru round-trips pra Time.zone.local Brasilia (-03:00)" do
    future = 3.days.from_now.to_date
    assert_difference("Divulgacao.count", 1) do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future.strftime("%Y-%m-%dT14:00") }
      }
    end

    d = Divulgacao.last
    assert_equal Time.zone.local(future.year, future.month, future.day, 14, 0), d.scheduled_for
    assert_equal(-3 * 3600, d.scheduled_for.utc_offset)
  end

  test "criar a divulgacao nao transforma Arte#scheduled_on num datetime — continua Date sem hora" do
    post admin_client_divulgacoes_path(@client), params: {
      divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
    }
    assert_redirected_to admin_client_divulgacao_path(@client, Divulgacao.last)

    @arte.reload
    assert_kind_of Date, @arte.scheduled_on
    assert_not @arte.scheduled_on.respond_to?(:hour)
  end

  test "scheduled_for com lixo impossivel de parsear casta pra nil e cai no presence — sem 500" do
    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: "not-a-date" }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "Informe a data e hora do envio."
  end

  # --- DIVU-09 snapshot congelado -------------------------------------

  test "renomear e desativar o grupo apos criar nao altera o snapshot group_name/remote_jid" do
    original_name = @g1.display_name
    divulgacao = @client.divulgacoes.create!(
      arte:          @arte,
      scheduled_for: 3.days.from_now,
      divulgacao_grupos: [ DivulgacaoGrupo.new(whatsapp_group: @g1, group_name: @g1.display_name, remote_jid: @g1.remote_jid) ]
    )
    dg = divulgacao.divulgacao_grupos.first

    @g1.update!(subject: "Nome totalmente novo do grupo")
    @g1.update!(active: false)
    dg.reload

    assert_equal original_name, dg.group_name
    assert_equal "g1@g.us", dg.remote_jid
  end

  # --- Task 3: cada mensagem de validacao chega pela caixa errors[:base] ---

  def future_param = 3.days.from_now.strftime("%Y-%m-%dT%H:%M")

  test "arte pending -> re-render :new com 'A arte selecionada nao esta aprovada.' (DIVU-02)" do
    arte_pending = @client.artes.new(
      scheduled_on: Date.current, platform: :instagram, media_type: :image,
      status: :pending, title: "Arte Pendente"
    )
    arte_pending.media_file.attach(fixture_file_upload("sample.jpg", "image/jpeg"))
    arte_pending.save!

    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: arte_pending.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "A arte selecionada não está aprovada. Só artes aprovadas podem ser agendadas para divulgação."
  end

  test "arte com external_url (sem arquivo) -> 'Esta arte usa um link externo.' (DIVU-03)" do
    arte_link = @client.artes.create!(
      scheduled_on: Date.current, platform: :instagram, media_type: :image,
      status: :approved, title: "Arte com Link", external_url: "https://drive.google.com/file/x"
    )

    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: arte_link.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "Esta arte usa um link externo. Faça o upload do arquivo na arte antes de agendar a divulgação."
  end

  test "arquivo acima do teto de 16 MB -> mensagem com tamanho atual e limite (DIVU-04)" do
    arte_grande = @client.artes.new(
      scheduled_on: Date.current, platform: :instagram, media_type: :image,
      status: :approved, title: "Arte Grande"
    )
    arte_grande.media_file.attach(fixture_file_upload("sample.jpg", "image/jpeg"))
    arte_grande.save!
    arte_grande.media_file.blob.update_column(:byte_size, 20.megabytes)

    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: arte_grande.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "20 MB"
    assert_includes response.body, "16 MB"
    assert_includes response.body, "Comprima ou reenvie um arquivo menor na arte."
  end

  test "arte caption_only aprovada + grupo valido + futuro -> cria a divulgacao (DIVU-03, caption_only IN escopo)" do
    arte_texto = @client.artes.new(
      scheduled_on: Date.current, platform: :instagram, media_type: :caption_only,
      status: :approved, title: "Arte Só Texto", caption: "Bom dia a todos!"
    )
    arte_texto.save!(validate: false) # media_source_present da Arte exige arquivo/link; caption_only e escopo da Divulgacao

    assert_difference("Divulgacao.count", 1) do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: arte_texto.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: future_param }
      }
    end

    assert_redirected_to admin_client_divulgacao_path(@client, Divulgacao.last)
  end

  test "scheduled_for no passado -> 'A data e hora do envio precisam estar no futuro.'" do
    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(@client), params: {
        divulgacao: { arte_id: @arte.id, whatsapp_group_ids: [ @g1.id ], scheduled_for: 1.hour.ago.strftime("%Y-%m-%dT%H:%M") }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "A data e hora do envio precisam estar no futuro."
  end

  test "SEG-02 backstop no nivel do model: arte do cliente B + divulgacao do cliente A e invalida" do
    _client_b, _group_b, arte_b = build_client_b

    d = @client.divulgacoes.new(
      arte:          arte_b,
      scheduled_for: 3.days.from_now,
      divulgacao_grupos: [ DivulgacaoGrupo.new(whatsapp_group: @g1, group_name: @g1.display_name, remote_jid: @g1.remote_jid) ]
    )

    assert_not d.valid?
    assert_includes d.errors[:base], "A arte e os grupos precisam ser do mesmo cliente."
  end

  # --- Task 1: #new renderiza a prévia real + placeholder (DIVU-06) ------

  test "GET new renderiza a prévia com a mídia real pelo proxy path, a legenda verbatim e o placeholder" do
    @arte.update!(caption: "Promoção imperdível!\nSó hoje até as 18h.")

    arte_texto = @client.artes.new(
      scheduled_on: Date.current, platform: :instagram, media_type: :caption_only,
      status: :approved, title: "Arte Só Texto", caption: "Mensagem de texto pura."
    )
    arte_texto.save!(validate: false)

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    # mídia real streamada pela rota proxy auth-gated (não url_for / rails_blob_path / presign)
    assert_includes response.body, "/rails/active_storage/blobs/proxy"
    assert_no_match %r{/rails/active_storage/blobs/redirect}, response.body
    # legenda verbatim da arte com imagem
    assert_includes response.body, "Promoção imperdível!"
    # arte caption_only -> marcador de texto no lugar da mídia
    assert_includes response.body, "(sem mídia — mensagem de texto)"
    # placeholder e header da prévia
    assert_includes response.body, "Selecione uma arte para ver a prévia."
    assert_includes response.body, "Prévia — é exatamente isto que vai ao grupo"
    assert_includes response.body, "Legenda (enviada sem alteração):"
  end

  test "GET new: uma legenda com <script> aparece escapada (auto-escape do ERB), nunca inerte no DOM" do
    @arte.update!(caption: "<script>alert('xss')</script> confira já")

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_includes response.body, "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;"
    assert_no_match %r{<script>alert\('xss'\)</script>}, response.body
  end

  # --- Task 2: estimativa de duração no #new (DIVU-07) ------------------

  test "GET new: o span da estimativa renderiza com o zero-state '—' e carrega min/max value" do
    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_match %r{<span data-divulgacao-estimate-target="text">\s*—\s*</span>}, response.body
    assert_includes response.body, %(data-divulgacao-estimate-min-value="25")
    assert_includes response.body, %(data-divulgacao-estimate-max-value="45")
    assert_includes response.body, "Estimativa de duração"
    assert_includes response.body, "Tempo aproximado do disparo, do primeiro ao último grupo."
  end

  # --- Task 3: fiação ponta a ponta dos três controllers no #new --------

  test "GET new (2 artes aprovadas + 3 grupos): um pane por arte, placeholder, estimativa, marcadores do picker, min/max e ordem dos campos" do
    arte_texto = @client.artes.new(
      scheduled_on: Date.current, platform: :instagram, media_type: :caption_only,
      status: :approved, title: "Arte Só Texto 2", caption: "Texto puro."
    )
    arte_texto.save!(validate: false)
    @instance.whatsapp_groups.create!(remote_jid: "g3@g.us", subject: "Grupo Três", active: true, synced_at: Time.current)

    get new_admin_client_divulgacao_path(@client)
    assert_response :success

    b = response.body
    panes = b.scan('data-divulgacao-preview-target="pane"').size
    assert_equal @client.artes.approved.count, panes
    assert_equal 2, panes
    assert_includes b, %(data-arte-id="#{@arte.id}")
    assert_includes b, %(data-arte-id="#{arte_texto.id}")

    assert_includes b, "Selecione uma arte para ver a prévia."
    assert_match %r{<span data-divulgacao-estimate-target="text">\s*—\s*</span>}, b
    assert_includes b, "data-picker-select-all"
    assert_includes b, "data-picker-counter"
    assert_includes b, %(data-divulgacao-estimate-min-value="25")
    assert_includes b, %(data-divulgacao-estimate-max-value="45")

    # os três controllers, uma vez cada, na fiação esperada. O data-action do
    # <select> de arte vem do hash data: do collection_select — o Rails escapa o
    # "->" para "-&gt;" no HTML serializado (o browser decodifica de volta ao
    # ler getAttribute, então o Stimulus funciona); asserimos sem o prefixo.
    assert_includes b, "divulgacao-preview#show"
    assert_includes b, "change->divulgacao-estimate#recompute change->picker#refresh"
    assert_equal 1, b.scan('data-controller="picker"').size
    assert_equal 1, b.scan('data-controller="divulgacao-estimate"').size

    # ordem dos campos: arte select → picker → datetime → estimativa → preview
    assert_operator b.index('name="divulgacao[arte_id]"'), :<, b.index("data-picker-select-all")
    assert_operator b.index("data-picker-select-all"), :<, b.index('name="divulgacao[scheduled_for]"')
    assert_operator b.index('name="divulgacao[scheduled_for]"'), :<, b.index('data-divulgacao-estimate-target="text"')
    assert_operator b.index('data-divulgacao-estimate-target="text"'), :<, b.index("Prévia — é exatamente isto que vai ao grupo")
  end

  test "GET new (exatamente 1 arte aprovada): o único pane renderiza e a página não quebra" do
    assert_equal 1, @client.artes.approved.count

    get new_admin_client_divulgacao_path(@client)
    assert_response :success

    assert_equal 1, response.body.scan('data-divulgacao-preview-target="pane"').size
    assert_includes response.body, %(data-arte-id="#{@arte.id}")
  end

  # --- Task 1: #new guards + estados vazios/bloqueados + index completo ---

  test "GET new sem whatsapp_instance -- empty state, sem <form" do
    client_sem_instancia = Client.create!(name: "Sem Instancia", password: "senha1234", password_confirmation: "senha1234")

    get new_admin_client_divulgacao_path(client_sem_instancia)

    assert_response :success
    assert_includes response.body, "Nenhuma instância de WhatsApp"
    # A layout tem seu proprio <form> de logout — o marcador real de "form de
    # divulgacao NAO renderizado" e a ausencia do campo arte_id.
    assert_no_match(/name="divulgacao\[arte_id\]"/, response.body)
  end

  test "GET new com instancia disconnected -- banner amber + submit disabled, form ainda renderiza" do
    @instance.update!(connection_state: :disconnected)

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_includes response.body, "A instância de WhatsApp deste cliente está desconectada. Reconecte o número antes de agendar uma divulgação."
    assert_match(/<form/, response.body)
    assert_match(/<input[^>]*type="submit"[^>]*disabled/, response.body)
  end

  test "GET new sem arte aprovada -- empty state, sem <form" do
    @arte.update!(status: :pending)

    get new_admin_client_divulgacao_path(@client)

    assert_response :success
    assert_includes response.body, "Nenhuma arte aprovada"
    assert_no_match(/name="divulgacao\[arte_id\]"/, response.body)
  end

  test "POST create sem whatsapp_instance -- re-render :new 422, zero linhas" do
    client_sem_instancia = Client.create!(name: "Sem Instancia Create", password: "senha1234", password_confirmation: "senha1234")
    arte = client_sem_instancia.artes.new(scheduled_on: Date.current, platform: :instagram, media_type: :caption_only, status: :approved, title: "Arte X", caption: "Oi")
    arte.save!(validate: false)

    assert_no_difference "Divulgacao.count" do
      post admin_client_divulgacoes_path(client_sem_instancia), params: {
        divulgacao: { arte_id: arte.id, scheduled_for: future_param }
      }
    end

    assert_response :unprocessable_entity
    assert_includes response.body, "Nenhuma instância de WhatsApp"
  end

  test "GET index vazio -- empty state com Nova divulgacao" do
    client_vazio = Client.create!(name: "Sem Divulgacoes", password: "senha1234", password_confirmation: "senha1234")

    get admin_client_divulgacoes_path(client_vazio)

    assert_response :success
    assert_includes response.body, "Nenhuma divulgação agendada"
  end

  test "GET index com 2 registros -- table + 2 links Ver + datetime com (BRT)" do
    d1 = @client.divulgacoes.create!(
      arte: @arte, scheduled_for: 3.days.from_now,
      divulgacao_grupos: [ DivulgacaoGrupo.new(whatsapp_group: @g1, group_name: @g1.display_name, remote_jid: @g1.remote_jid) ]
    )
    d2 = @client.divulgacoes.create!(
      arte: @arte, scheduled_for: 4.days.from_now,
      divulgacao_grupos: [ DivulgacaoGrupo.new(whatsapp_group: @g2, group_name: @g2.display_name, remote_jid: @g2.remote_jid) ]
    )

    get admin_client_divulgacoes_path(@client)

    assert_response :success
    assert_match(/<table/, response.body)
    assert_equal 2, response.body.scan(">Ver<").size
    assert_includes response.body, "(BRT)"
    [ d1, d2 ].each { |d| assert_includes response.body, admin_client_divulgacao_path(@client, d) }
  end

  # --- Task 2 (30-03): placar por grupo na historia, sem N+1 -------------

  test "GET index mostra o placar por grupo de cada divulgacao (ACOMP-03)" do
    d = build_divulgacao_agendada(groups: [ @g1, @g2 ])
    dg_enviado = d.divulgacao_grupos.find_by!(group_name: @g1.display_name)
    dg_falhou  = d.divulgacao_grupos.find_by!(group_name: @g2.display_name)
    dg_enviado.update!(status: :enviado, sent_at: Time.current, evolution_message_id: "x")
    dg_falhou.update!(status: :falhou, error_code: "instancia_desconectada")

    get admin_client_divulgacoes_path(@client)

    assert_response :success
    assert_includes response.body, "1 enviados · 1 falhou"
  end

  test "GET index nao dispara query extra por linha pra montar o placar (T-30-11, sem N+1)" do
    3.times do |i|
      g = @instance.whatsapp_groups.create!(remote_jid: "n1-#{i}@g.us", subject: "Grupo N#{i}", active: true, synced_at: Time.current)
      build_divulgacao_agendada(groups: [ g ])
    end

    queries = []
    subscriber = ->(_name, _started, _finished, _unique_id, payload) { queries << payload[:sql].to_s }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      get admin_client_divulgacoes_path(@client)
    end
    assert_response :success

    dg_queries = queries.select { |q| q.match?(/FROM\s+"?divulgacao_grupos"?/i) }
    assert_equal 1, dg_queries.size,
      "esperava exatamente 1 query em divulgacao_grupos (o preload via includes), achou #{dg_queries.size}: #{dg_queries.inspect}"
  end

  # --- Task 2: #show + #cancel + Divulgacao#cancelar! ---------------------

  def build_divulgacao_agendada(client: @client, arte: @arte, groups: [ @g1, @g2 ])
    client.divulgacoes.create!(
      arte: arte, scheduled_for: 3.days.from_now,
      divulgacao_grupos: groups.map { |g| DivulgacaoGrupo.new(whatsapp_group: g, group_name: g.display_name, remote_jid: g.remote_jid) }
    )
  end

  test "GET show de divulgacao agendada -- tres secoes, (BRT), grupos pendente pill, botao cancelar" do
    d = build_divulgacao_agendada

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Detalhes"
    assert_includes response.body, "Grupos (2)"
    assert_includes response.body, "Prévia"
    assert_includes response.body, "(BRT)"
    assert_includes response.body, "Grupo Um"
    assert_includes response.body, "Grupo Dois"
    assert_equal 2, response.body.scan("Pendente").size
    assert_includes response.body, "Cancelar divulgação"
  end

  test "GET show de divulgacao cancelada -- banner neutro, pill vermelha Cancelada, sem botao cancelar, grupos preservados" do
    d = build_divulgacao_agendada
    d.cancelar!

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Esta divulgação foi cancelada em"
    assert_includes response.body, "Nenhum envio será feito."
    assert_includes response.body, "Cancelada"
    assert_includes response.body, "text-[#EE3537]" # pill vermelha, nao a cor de acao
    assert_no_match(/Cancelar divulgação/, response.body)
    assert_includes response.body, "Grupo Um"
    assert_includes response.body, "Grupo Dois"
  end

  test "PATCH cancel numa divulgacao agendada -- flipa pra cancelada, preserva registro/grupos, notice" do
    d = build_divulgacao_agendada

    assert_no_difference [ "Divulgacao.count", "DivulgacaoGrupo.count" ] do
      patch cancel_admin_client_divulgacao_path(@client, d)
    end

    assert_redirected_to admin_client_divulgacao_path(@client, d)
    assert_equal "Divulgação cancelada. Nenhum envio será feito.", flash[:notice]
    assert_equal "cancelada", d.reload.status
    assert_equal 2, d.divulgacao_grupos.count
  end

  test "PATCH cancel numa divulgacao ja cancelada -- no-op, alert de guarda" do
    d = build_divulgacao_agendada
    d.cancelar!

    assert_no_difference "Divulgacao.count" do
      patch cancel_admin_client_divulgacao_path(@client, d)
    end

    assert_redirected_to admin_client_divulgacao_path(@client, d)
    assert_equal "Só é possível cancelar uma divulgação ainda agendada.", flash[:alert]
    assert_equal "cancelada", d.reload.status
  end

  test "GET show / PATCH cancel de divulgacao de OUTRO cliente -- 404, nada vaza no corpo" do
    _client_b, group_b, arte_b = build_client_b
    d_b = build_divulgacao_agendada(client: _client_b, arte: arte_b, groups: [ group_b ])

    get admin_client_divulgacao_path(@client, d_b)
    assert_response :not_found
    refute_includes response.body, arte_b.title
    refute_includes response.body, group_b.subject
    refute_includes response.body, group_b.remote_jid

    patch cancel_admin_client_divulgacao_path(@client, d_b)
    assert_response :not_found

    d_b.reload
    assert_equal "agendada", d_b.status
  end

  # --- Task 1 (30-02): #resend (ACOMP-02) -------------------------------

  test "POST resend numa linha falhou -- reseta pra pendente, reenfileira o job, reabre concluida->em_andamento" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada", sent_at: Time.current, evolution_message_id: "abc123")
    d.update!(status: :concluida)

    assert_enqueued_with(job: Whatsapp::SendToGroupJob, args: [ dg ]) do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg)
    end

    dg.reload
    assert_equal "pendente", dg.status
    assert_nil dg.error_code
    assert_nil dg.sent_at
    assert_nil dg.evolution_message_id
    assert_equal "em_andamento", d.reload.status
  end

  test "POST resend numa linha falhou com error_code arte_nao_aprovada e arte atualmente reprovada -- reabre sem 500 (CR-01)" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "arte_nao_aprovada", sent_at: Time.current, evolution_message_id: "abc123")
    d.update!(status: :concluida)
    # arte perdeu a aprovacao depois do agendamento -- exatamente o cenario que
    # fez esta linha falhar com "arte_nao_aprovada" em primeiro lugar. Um
    # update! ingenuo em @divulgacao re-validaria arte_deve_estar_aprovada e
    # levantaria RecordInvalid (sem rescue_from -- 500).
    @arte.update!(status: :change_requested)

    assert_enqueued_with(job: Whatsapp::SendToGroupJob, args: [ dg ]) do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg)
    end

    assert_response :redirect
    dg.reload
    assert_equal "pendente", dg.status
    assert_nil dg.error_code
    assert_nil dg.sent_at
    assert_nil dg.evolution_message_id
    assert_equal "em_andamento", d.reload.status
  end

  test "POST resend numa linha incerto com divulgacao ainda em_andamento -- reseta e reenfileira, sem mexer no status da divulgacao" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :incerto, error_code: "Unknown: timeout")
    d.update!(status: :em_andamento)

    assert_enqueued_with(job: Whatsapp::SendToGroupJob, args: [ dg ]) do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg)
    end

    assert_equal "pendente", dg.reload.status
    assert_equal "em_andamento", d.reload.status
  end

  test "POST resend numa divulgacao cancelada -- recusa, sem mutacao, sem enqueue, flash alert" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")
    d.cancelar!

    assert_no_enqueued_jobs do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg)
    end

    assert_redirected_to admin_client_divulgacao_path(@client, d)
    assert_equal "Não é possível reenviar: esta divulgação foi cancelada.", flash[:alert]
    dg.reload
    assert_equal "falhou", dg.status
    assert_equal "instancia_desconectada", dg.error_code
  end

  test "POST resend numa linha ja enviado -- recusa, nao apaga sent_at/evolution_message_id, sem enqueue (CR-02)" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    sent_at = 1.hour.ago
    dg.update!(status: :enviado, sent_at: sent_at, evolution_message_id: "msg-already-sent")

    assert_no_enqueued_jobs do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg)
    end

    assert_redirected_to admin_client_divulgacao_path(@client, d)
    assert_equal "Só é possível reenviar um grupo que falhou ou ficou incerto.", flash[:alert]
    dg.reload
    assert_equal "enviado", dg.status
    assert_equal "msg-already-sent", dg.evolution_message_id
    assert_in_delta sent_at, dg.sent_at, 1
  end

  test "POST resend com divulgacao_id ou id de grupo de OUTRO cliente -- 404, nada vaza, sem enqueue" do
    _client_b, group_b, arte_b = build_client_b
    d_b = build_divulgacao_agendada(client: _client_b, arte: arte_b, groups: [ group_b ])
    dg_b = d_b.divulgacao_grupos.first
    dg_b.update!(status: :falhou, error_code: "instancia_desconectada")

    d_a = build_divulgacao_agendada
    dg_a = d_a.divulgacao_grupos.first
    dg_a.update!(status: :falhou)

    # divulgacao_id de B pela URL de A
    assert_no_enqueued_jobs do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d_b, dg_b)
    end
    assert_response :not_found
    refute_includes response.body, group_b.subject
    refute_includes response.body, group_b.remote_jid

    # divulgacao de A, mas id de grupo pertence a B -- 2o hop tem que 404 tambem
    assert_no_enqueued_jobs do
      post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d_a, dg_b)
    end
    assert_response :not_found

    dg_b.reload
    assert_equal "falhou", dg_b.status
  end

  # --- Task 2 (30-02): resend.turbo_stream.erb + botao Reenviar ----------

  test "POST resend as turbo_stream -- dois replace nos alvos dom_id(dg)/dom_id(divulgacao,:progresso), com reenfileirado" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")

    post resend_admin_client_divulgacao_divulgacao_grupo_path(@client, d, dg), as: :turbo_stream

    assert_response :success
    assert_equal 2, response.body.scan('action="replace"').size
    assert_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(dg)}")
    assert_includes response.body, %(target="#{ActionView::RecordIdentifier.dom_id(d, :progresso)}")
    assert_includes response.body, "· reenfileirado"
    assert_includes response.body, "Pendente"
  end

  test "GET show com todas as linhas pendente -- nenhum botao Reenviar (zero-one-many: zero)" do
    d = build_divulgacao_agendada

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_no_match(/Reenviar/, response.body)
  end

  test "GET show com exatamente uma linha falhou -- exatamente um botao Reenviar (zero-one-many: one)" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_equal 1, response.body.scan(">Reenviar<").size
    assert_includes response.body, "Reenviar esta arte para o grupo &quot;#{dg.group_name}&quot;"
  end

  test "GET show com status mistos -- Reenviar so em falhou/incerto, nunca pendente/enviado (zero-one-many: many)" do
    g3 = @instance.whatsapp_groups.create!(remote_jid: "g3@g.us", subject: "Grupo Tres",   active: true, synced_at: Time.current)
    g4 = @instance.whatsapp_groups.create!(remote_jid: "g4@g.us", subject: "Grupo Quatro", active: true, synced_at: Time.current)
    d = build_divulgacao_agendada(groups: [ @g1, @g2, g3, g4 ])
    dg_enviado = d.divulgacao_grupos.find_by!(group_name: @g2.display_name)
    dg_falhou  = d.divulgacao_grupos.find_by!(group_name: g3.display_name)
    dg_incerto = d.divulgacao_grupos.find_by!(group_name: g4.display_name)
    dg_enviado.update!(status: :enviado, sent_at: Time.current, evolution_message_id: "x")
    dg_falhou.update!(status: :falhou, error_code: "instancia_desconectada")
    dg_incerto.update!(status: :incerto, error_code: "Unknown: timeout")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_equal 2, response.body.scan(">Reenviar<").size
    assert_includes response.body, "Reenviar esta arte para o grupo &quot;#{dg_falhou.group_name}&quot;"
    assert_includes response.body, "Reenviar esta arte para o grupo &quot;#{dg_incerto.group_name}&quot;"
  end

  test "GET show de divulgacao cancelada com linha falhou -- nenhum botao Reenviar mesmo em linha recuperavel" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")
    d.cancelar!

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_no_match(/Reenviar/, response.body)
  end

  test "_grupo_row renderiza sem o local just_resent (render normal / broadcast ao vivo nao passam)" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_no_match(/reenfileirado/, response.body)
  end

  # --- Task 3 (30-03): sub-linhas error_code / sent_at em _grupo_row -----

  test "GET show de linha enviado mostra 'Enviado em ... (BRT)'" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :enviado, sent_at: Time.zone.local(2025, 9, 15, 14, 0), evolution_message_id: "abc123")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Enviado em 15/09/2025 14:00 (BRT)"
  end

  test "GET show de linha falhou com error_code sentinela mostra o texto pt-BR mapeado" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "instancia_desconectada")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Motivo: o número do cliente estava desconectado no momento do envio."
  end

  test "GET show de linha falhou com error_code ja redigido -- [url-redigida] verbatim, sem http/X-Amz cru (T-30-10)" do
    d = build_divulgacao_agendada
    dg = d.divulgacao_grupos.first
    dg.update!(status: :falhou, error_code: "failed to download resource: [url-redigida]")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Motivo: failed to download resource: [url-redigida]"
    refute_includes response.body, "Motivo: failed to download resource: http"
    refute_match(/Motivo:[^<]*X-Amz/, response.body)
  end

  test "GET show/index com linhas mistas -- so falhou/incerto mostram Motivo, so enviado mostra Enviado em, pendente nao mostra nada" do
    g3 = @instance.whatsapp_groups.create!(remote_jid: "sub3@g.us", subject: "Grupo Sub Tres", active: true, synced_at: Time.current)
    g4 = @instance.whatsapp_groups.create!(remote_jid: "sub4@g.us", subject: "Grupo Sub Quatro", active: true, synced_at: Time.current)
    d = build_divulgacao_agendada(groups: [ @g1, @g2, g3, g4 ])
    dg_pendente = d.divulgacao_grupos.find_by!(group_name: @g1.display_name)
    dg_enviado  = d.divulgacao_grupos.find_by!(group_name: @g2.display_name)
    dg_falhou   = d.divulgacao_grupos.find_by!(group_name: g3.display_name)
    dg_incerto  = d.divulgacao_grupos.find_by!(group_name: g4.display_name)
    dg_enviado.update!(status: :enviado, sent_at: Time.current, evolution_message_id: "x")
    dg_falhou.update!(status: :falhou, error_code: "instancia_desconectada")
    dg_incerto.update!(status: :incerto, error_code: "Unknown: timeout")

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_equal 1, response.body.scan("Enviado em ").size
    assert_equal 2, response.body.scan("Motivo: ").size
    refute_nil dg_pendente # linha pendente nao contribui pra nenhuma das duas contagens acima
  end

  # SC3: uma DivulgacaoGrupo congela group_name/remote_jid na criacao (DIVU-09).
  # Renomear/desativar o WhatsappGroup de origem DEPOIS do envio nao pode
  # alterar o que ja foi mostrado ao admin. Este teste falha se _grupo_row (ou
  # o placar) trocar dg.group_name por uma live lookup em dg.whatsapp_group.
  test "SC3: renomear/desativar o WhatsappGroup de origem nao muda o group_name congelado no show; index/placar seguem intactos" do
    d = build_divulgacao_agendada(groups: [ @g1 ])
    dg = d.divulgacao_grupos.first
    nome_original = dg.group_name
    assert_equal "Grupo Um", nome_original

    @g1.update!(subject: "Novo Nome Renomeado", active: false)

    # #show renderiza dg.group_name (o snapshot) via _grupo_row -- nunca uma
    # live lookup em dg.whatsapp_group.display_name.
    get admin_client_divulgacao_path(@client, d)
    assert_response :success
    assert_includes response.body, nome_original
    refute_includes response.body, "Novo Nome Renomeado"

    # index nao lista nomes de grupo (so contagem + placar) -- a garantia aqui
    # e que a renomeacao/desativacao da origem nao quebra a pagina nem muda o
    # placar computado a partir do snapshot congelado.
    get admin_client_divulgacoes_path(@client)
    assert_response :success
    assert_includes response.body, "1 pendentes"
    refute_includes response.body, "Novo Nome Renomeado"

    assert_equal nome_original, dg.reload.group_name
  end

  test "GET show de divulgacao com zero divulgacao_grupos -- Grupos (0), sem erro (backstop)" do
    d = @client.divulgacoes.new(arte: @arte, scheduled_for: 3.days.from_now)
    d.save!(validate: false) # ao_menos_um_grupo bloquearia via form -- so alcancavel via console/backstop

    get admin_client_divulgacao_path(@client, d)

    assert_response :success
    assert_includes response.body, "Grupos (0)"
    assert_includes response.body, "Nenhum grupo."
  end

  test "nao existe rota destroy para divulgacoes" do
    d = build_divulgacao_agendada

    delete admin_client_divulgacao_path(@client, d)
    assert_response :not_found
    assert_not_nil Divulgacao.find_by(id: d.id)
  end
end
