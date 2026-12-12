require "test_helper"

class AdminWhatsappGroupsControllerTest < ActionDispatch::IntegrationTest
  ADMIN_EMAIL    = "admin_wa_groups@calendario-divulgacoes.example"
  ADMIN_PASSWORD = ENV.fetch("ADMIN_PASSWORD", "SenhaSegura123!")

  setup do
    @admin = User.find_or_create_by!(email_address: ADMIN_EMAIL) do |u|
      u.password = ADMIN_PASSWORD
      u.password_confirmation = ADMIN_PASSWORD
    end
    sign_in_as(@admin)

    @client = Client.create!(
      name: "WA Groups Controller Test",
      password: "senha1234",
      password_confirmation: "senha1234"
    )
  end

  teardown do
    Rails.cache.delete("wa_groups_sync_#{@instance&.instance_name}")
  end

  # --- #index (CR-01: paginacao do picker) --------------------------------

  # 27-REVIEW.md CR-01/WR-B: prova comprometida em automated test de que a pagina 1 renderiza
  # exatamente 25 linhas (nunca as 30+) e a pagina 2 renderiza o restante -- sem isso, reverter
  # o `groups: @active_groups` do index.html.erb ou o fallback `local_assigns[:groups] ||` do
  # picker (que fazia a picker sempre re-resolver a query INTEIRA, ignorando @pagy) passaria
  # zero testes vermelhos.
  test "index renderiza exatamente 25 checkboxes na pagina 1 e o restante na pagina 2" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected,
      groups_synced_at: Time.current
    )
    30.times do |i|
      @instance.whatsapp_groups.create!(
        remote_jid: format("g%02d@g.us", i),
        subject: format("Grupo %02d", i),
        active: true,
        synced_at: Time.current
      )
    end

    get admin_client_whatsapp_groups_path(@client)
    assert_response :success
    assert_equal 25, response.body.scan('type="checkbox"').size

    get admin_client_whatsapp_groups_path(@client), params: { page: 2 }
    assert_response :success
    assert_equal 5, response.body.scan('type="checkbox"').size
  end

  # --- #sync -----------------------------------------------------------

  test "sync com instancia ausente nao enfileira e redireciona com alert" do
    assert_nil @client.whatsapp_instance

    assert_no_enqueued_jobs do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "A instância está desconectada. Reconecte o número antes de sincronizar os grupos.", flash[:alert]
  end

  test "sync com instancia desconectada nao enfileira e redireciona com alert" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :disconnected
    )

    assert_no_enqueued_jobs do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "A instância está desconectada. Reconecte o número antes de sincronizar os grupos.", flash[:alert]
    assert_equal "idle", @instance.reload.groups_sync_state
  end

  test "sync com instancia conectada enfileira o job, marca syncing e mostra notice" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected
    )
    Rails.cache.delete("wa_groups_sync_#{@instance.instance_name}")

    assert_enqueued_with(job: Whatsapp::SyncGroupsJob, args: [ @instance ]) do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Sincronização iniciada. Os grupos aparecem aqui em instantes.", flash[:notice]
    assert @instance.reload.groups_sync_syncing?
  end

  # 27-REVIEW.md WR-02/WR-B: o gate real (groups_sync_syncing?) tem que bloquear um 2o POST
  # #sync enquanto o 1o job ainda esta rodando, MESMO depois do cache de 15s expirar (Pitfall 8) --
  # e sobretudo NUNCA enfileirar um 2o job pra mesma instancia (a race que WR-02 fechou). Sem
  # este teste, reverter o gate ou o guard `unless @instance.connected?` acima dele passaria
  # zero testes vermelhos.
  test "sync com groups_sync_state=syncing bloqueia o 2o POST, nao enfileira de novo, mostra notice de andamento" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected,
      groups_sync_state: :syncing
    )
    # cache TTL de 15s ja expirado -- exatamente a janela que o WR-02 fechou: sem o gate em
    # groups_sync_syncing?, o guard de cache sozinho deixaria passar um 2o job aqui.
    Rails.cache.delete("wa_groups_sync_#{@instance.instance_name}")

    assert_no_enqueued_jobs do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Sincronização já em andamento.", flash[:notice]
    assert @instance.reload.groups_sync_syncing?
  end

  # 31-REVIEW.md WR-02: com instância compartilhada, o guard tem que bloquear o
  # #sync de um cliente-IRMÃO enquanto OUTRO irmão (mesmo instance_name, linha
  # id diferente) já está com groups_sync_state=syncing -- sem isso, os dois
  # clientes cada um passa pelo próprio guard (id diferente) e disparam dois
  # Whatsapp::SyncGroupsJob concorrentes para a MESMA conexão física, correndo
  # com batch_started_at diferentes na passada de desativação do
  # GroupSynchronizer (a race que este finding fecha). Sem o `.siblings.
  # groups_sync_syncing.exists?`, reverter para `@instance.groups_sync_syncing?`
  # passaria zero testes vermelhos aqui.
  test "sync bloqueia quando uma IRMÃ (mesmo instance_name) já está syncing, mesmo com o cache expirado" do
    nome_compartilhado = WhatsappInstance.evolution_name_for(@client)
    @instance = @client.create_whatsapp_instance!(
      instance_name: nome_compartilhado,
      connection_state: :connected,
      groups_sync_state: :idle
    )

    cliente_irmao = Client.create!(
      name: "WA Groups Controller Test Irmão",
      password: "senha1234",
      password_confirmation: "senha1234"
    )
    irma_syncing = cliente_irmao.create_whatsapp_instance!(
      instance_name: nome_compartilhado,
      connection_state: :connected,
      groups_sync_state: :syncing
    )

    # Cache TTL já expirado -- sem o gate por-irmã, o guard de cache sozinho
    # deixaria passar (chave `wa_groups_sync_#{instance_name}` também já foi
    # liberada, então SÓ o gate `groups_sync_syncing?` protege esta janela).
    Rails.cache.delete("wa_groups_sync_#{nome_compartilhado}")

    assert_no_enqueued_jobs do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Sincronização já em andamento.", flash[:notice]
    # A linha do cliente atual continua idle -- foi a irmã que estava syncing,
    # a prova de que o guard olhou para o conjunto de irmãs, não só self.
    assert @instance.reload.groups_sync_idle?
    assert irma_syncing.reload.groups_sync_syncing?
  ensure
    Rails.cache.delete("wa_groups_sync_#{nome_compartilhado}")
  end

  test "sync com falha ao enfileirar mostra o alert e volta o estado para idle" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected
    )
    Rails.cache.delete("wa_groups_sync_#{@instance.instance_name}")

    Whatsapp::SyncGroupsJob.stub(:perform_later, ->(*) { raise "fila indisponível" }) do
      post sync_admin_client_whatsapp_groups_path(@client)
    end

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Não foi possível iniciar a sincronização. Tente de novo em instantes.", flash[:alert]
    assert @instance.reload.groups_sync_idle?
  end

  # --- #sync_status ------------------------------------------------------

  test "sync_status devolve exatamente as 4 chaves esperadas, sem nomes/JIDs de grupo" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected,
      groups_synced_at: Time.zone.local(2026, 8, 30, 14, 5),
      groups_sync_state: :idle
    )
    @instance.whatsapp_groups.create!(remote_jid: "1@g.us", subject: "Grupo Segredo", active: true, synced_at: Time.current)
    @instance.whatsapp_groups.create!(remote_jid: "2@g.us", subject: "Grupo Inativo", active: false, synced_at: Time.current)

    get sync_status_admin_client_whatsapp_groups_path(@client)

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal %w[count error synced_at syncing], body.keys.sort
    assert_equal false, body["syncing"]
    assert_equal @instance.groups_synced_at.iso8601, body["synced_at"]
    assert_nil body["error"]
    assert_equal 1, body["count"]

    refute_includes response.body, "Grupo Segredo"
    refute_includes response.body, "1@g.us"
    refute_includes response.body, "2@g.us"
  end

  test "sync_status sem instancia devolve os defaults sem erro 500" do
    assert_nil @client.whatsapp_instance

    get sync_status_admin_client_whatsapp_groups_path(@client)

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal false, body["syncing"]
    assert_nil body["synced_at"]
    assert_nil body["error"]
    assert_equal 0, body["count"]
  end

  # --- #update_selection (fase 34, D-12) ----------------------------------

  test "index mostra checkbox habilitado por grupo ativo, marcado se escolhido, e o form de salvar seleção" do
    instance = connected_instance!
    escolhido = instance.whatsapp_groups.create!(remote_jid: "e1@g.us", subject: "Escolhido", active: true, selected: true, synced_at: Time.current)
    desmarcado = instance.whatsapp_groups.create!(remote_jid: "d1@g.us", subject: "Desmarcado", active: true, selected: false, synced_at: Time.current)

    get admin_client_whatsapp_groups_path(@client)

    assert_response :success
    assert_select "form[action=?][method=post]", update_selection_admin_client_whatsapp_groups_path(@client) do
      assert_select "input[type=hidden][name='_method'][value=patch]"
      assert_select "input[type=checkbox][name='selected_group_ids[]'][value=?][checked]:not([disabled])", escolhido.id.to_s
      assert_select "input[type=checkbox][name='selected_group_ids[]'][value=?]:not([checked]):not([disabled])", desmarcado.id.to_s
      assert_select "input[type=hidden][name='page_group_ids[]']", count: 2
      assert_select "button", text: "Salvar seleção"
    end
  end

  test "update_selection grava marcados e desmarcados só entre os grupos da página" do
    instance = connected_instance!
    a = instance.whatsapp_groups.create!(remote_jid: "a@g.us", subject: "A", active: true, selected: false, synced_at: Time.current)
    b = instance.whatsapp_groups.create!(remote_jid: "b@g.us", subject: "B", active: true, selected: true, synced_at: Time.current)
    c = instance.whatsapp_groups.create!(remote_jid: "c@g.us", subject: "C", active: true, selected: true, synced_at: Time.current)
    fora_da_pagina = instance.whatsapp_groups.create!(remote_jid: "f@g.us", subject: "F", active: true, selected: false, synced_at: Time.current)

    patch update_selection_admin_client_whatsapp_groups_path(@client),
          params: { page_group_ids: [ a.id, b.id, c.id ], selected_group_ids: [ a.id, fora_da_pagina.id ] }

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Seleção de grupos salva. Só os grupos marcados aparecem para agendar divulgações.", flash[:notice]
    assert a.reload.selected
    assert_not b.reload.selected
    assert_not c.reload.selected
    assert_not fora_da_pagina.reload.selected, "id marcado fora da pagina e ignorado"
  end

  test "update_selection preserva a página na volta e ignora page não numérico" do
    connected_instance!.whatsapp_groups.create!(remote_jid: "p@g.us", subject: "P", active: true, synced_at: Time.current)
    group = @client.whatsapp_instance.whatsapp_groups.first

    patch update_selection_admin_client_whatsapp_groups_path(@client), params: { page: "2", page_group_ids: [ group.id ] }
    assert_redirected_to admin_client_whatsapp_groups_path(@client, page: 2)

    patch update_selection_admin_client_whatsapp_groups_path(@client), params: { page: "abc", page_group_ids: [ group.id ] }
    assert_redirected_to admin_client_whatsapp_groups_path(@client)
  end

  test "update_selection com id de grupo de OUTRO cliente nao grava nada e mostra Grupo não encontrado" do
    instance = connected_instance!
    meu = instance.whatsapp_groups.create!(remote_jid: "meu@g.us", subject: "Meu", active: true, selected: true, synced_at: Time.current)
    outro = Client.create!(name: "WA Groups Controller Test B", password: "senha1234", password_confirmation: "senha1234")
    alheio = outro.create_whatsapp_instance!(instance_name: WhatsappInstance.evolution_name_for(outro), connection_state: :connected)
                  .whatsapp_groups.create!(remote_jid: "alheio@g.us", subject: "Alheio", active: true, selected: true, synced_at: Time.current)

    patch update_selection_admin_client_whatsapp_groups_path(@client),
          params: { page_group_ids: [ meu.id, alheio.id ], selected_group_ids: [] }

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Grupo não encontrado.", flash[:alert]
    assert meu.reload.selected, "tudo ou nada: nenhum grupo muda"
    assert alheio.reload.selected
  ensure
    Rails.cache.delete("wa_groups_sync_#{outro && WhatsappInstance.evolution_name_for(outro)}")
  end

  test "update_selection sem instancia redireciona com alert" do
    assert_nil @client.whatsapp_instance

    patch update_selection_admin_client_whatsapp_groups_path(@client), params: { page_group_ids: [ 1 ] }

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Este cliente ainda não tem um número pareado.", flash[:alert]
  end

  test "update_selection sem ids válidos na página não grava e avisa" do
    instance = connected_instance!
    group = instance.whatsapp_groups.create!(remote_jid: "v@g.us", subject: "V", active: true, selected: true, synced_at: Time.current)

    patch update_selection_admin_client_whatsapp_groups_path(@client), params: { page_group_ids: [ "abc" ], selected_group_ids: [] }

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Nenhum grupo para salvar.", flash[:alert]
    assert group.reload.selected
  end

  test "update_selection nao mexe em grupo inativo" do
    instance = connected_instance!
    inativo = instance.whatsapp_groups.create!(remote_jid: "i@g.us", subject: "I", active: false, selected: true, synced_at: Time.current)

    patch update_selection_admin_client_whatsapp_groups_path(@client), params: { page_group_ids: [ inativo.id ], selected_group_ids: [] }

    assert_equal "Grupo não encontrado.", flash[:alert]
    assert inativo.reload.selected
  end

  test "show mostra se o grupo esta escolhido para divulgacoes" do
    instance = connected_instance!
    escolhido = instance.whatsapp_groups.create!(remote_jid: "se@g.us", subject: "SE", active: true, selected: true, synced_at: Time.current)
    desmarcado = instance.whatsapp_groups.create!(remote_jid: "sd@g.us", subject: "SD", active: true, selected: false, synced_at: Time.current)

    get admin_client_whatsapp_group_path(@client, escolhido)
    assert_includes response.body, "Escolhido para divulgações"
    assert_not_includes response.body, "Fora das divulgações"

    get admin_client_whatsapp_group_path(@client, desmarcado)
    assert_includes response.body, "Fora das divulgações"
  end

  # --- escopo cross-client (GRUPO-03 / SC5) -------------------------------

  test "sync_status escopado por client_id -- nunca reflete os grupos de outro cliente" do
    client_a = @client
    instance_a = client_a.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(client_a),
      connection_state: :connected
    )
    instance_a.whatsapp_groups.create!(remote_jid: "a1@g.us", subject: "Grupo A", active: true, synced_at: Time.current)

    client_b = Client.create!(name: "WA Groups Controller Test B", password: "senha1234", password_confirmation: "senha1234")
    instance_b = client_b.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(client_b),
      connection_state: :connected
    )
    instance_b.whatsapp_groups.create!(remote_jid: "b1@g.us", subject: "Grupo B", active: true, synced_at: Time.current)
    instance_b.whatsapp_groups.create!(remote_jid: "b2@g.us", subject: "Grupo B2", active: true, synced_at: Time.current)

    get sync_status_admin_client_whatsapp_groups_path(client_b)

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal 2, body["count"]
  ensure
    Rails.cache.delete("wa_groups_sync_#{instance_a&.instance_name}")
    Rails.cache.delete("wa_groups_sync_#{instance_b&.instance_name}")
  end

  # --- #show — teste canônico A×B (GRUPO-03/SC5) --------------------------

  test "show com id de grupo de OUTRO cliente -- RecordNotFound sem vazar subject/remote_jid de B" do
    client_a = @client
    instance_a = client_a.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(client_a),
      connection_state: :connected
    )
    group_a = instance_a.whatsapp_groups.create!(remote_jid: "a1@g.us", subject: "Grupo do A", active: true, synced_at: Time.current)

    client_b = Client.create!(name: "WA Groups Controller Test B", password: "senha1234", password_confirmation: "senha1234")
    instance_b = client_b.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(client_b),
      connection_state: :connected
    )
    group_b = instance_b.whatsapp_groups.create!(remote_jid: "b1@g.us", subject: "Segredo do B", active: true, synced_at: Time.current)

    get admin_client_whatsapp_group_path(client_a, group_b)

    assert_redirected_to admin_client_whatsapp_groups_path(client_a)
    assert_equal "Grupo não encontrado.", flash[:alert]
    refute_includes response.body.to_s, "Segredo do B"
    refute_includes response.body.to_s, "b1@g.us"

    get admin_client_whatsapp_group_path(client_a, group_a)

    assert_response :success
    assert_includes response.body, "Grupo do A"
  ensure
    Rails.cache.delete("wa_groups_sync_#{instance_a&.instance_name}")
    Rails.cache.delete("wa_groups_sync_#{instance_b&.instance_name}")
  end

  test "show com id inexistente -- RecordNotFound, mesmo redirect genérico" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected
    )

    get admin_client_whatsapp_group_path(@client, 999_999)

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Grupo não encontrado.", flash[:alert]
  end

  test "show com cliente sem whatsapp_instance -- RecordNotFound, sem NoMethodError" do
    assert_nil @client.whatsapp_instance

    get admin_client_whatsapp_group_path(@client, 1)

    assert_redirected_to admin_client_whatsapp_groups_path(@client)
    assert_equal "Grupo não encontrado.", flash[:alert]
  end

  test "invariante -- todo whatsapp_group resolve para um client via a instância" do
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected
    )
    @instance.whatsapp_groups.create!(remote_jid: "inv1@g.us", subject: "Grupo Invariante", active: true, synced_at: Time.current)

    assert_equal WhatsappGroup.count, WhatsappGroup.joins(whatsapp_instance: :client).count
  end

  private

  def connected_instance!
    @instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected,
      groups_synced_at: Time.current
    )
  end
end
