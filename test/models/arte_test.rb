require "test_helper"

class ArteTest < ActiveSupport::TestCase
  def setup
    @client = Client.create!(
      name: "Test",
      password: "senha123",
      password_confirmation: "senha123"
    )
    @arte_valida = Arte.new(
      client: @client,
      scheduled_on: Date.current,
      external_url: "https://drive.google.com/file/exemplo"
    )
  end

  test "arte sem scheduled_on é inválida" do
    arte = Arte.new(client: @client, external_url: "https://exemplo.com")
    assert_not arte.valid?
    assert_includes arte.errors[:scheduled_on], "não pode ficar em branco"
  end

  test "platform default é instagram" do
    assert_equal "instagram", Arte.new.platform
  end

  test "status default é pending" do
    assert_equal "pending", Arte.new.status
  end

  test "arte sem media_file e sem external_url é inválida" do
    arte = Arte.new(client: @client, scheduled_on: Date.current)
    assert_not arte.valid?
    assert_includes arte.errors[:base], "Precisa de arquivo ou link externo"
  end

  test "arte com external_url válido é válida" do
    assert @arte_valida.valid?, @arte_valida.errors.full_messages.inspect
  end

  test "revised! dispara broadcast para ClientCalendarChannel e AdminNotificationsChannel" do
    # broadcasts_revised_to_all faz User.order(:id).first e retorna cedo se nil.
    # Explicitamos a dependência para que a mensagem de falha seja clara caso
    # os fixtures de User sejam removidos (WR-02).
    assert User.exists?, "Este teste requer ao menos um User (fixture users.yml)"

    arte = Arte.create!(
      client: @client,
      scheduled_on: Date.current,
      platform: :instagram,
      media_type: :image,
      status: :change_requested,
      external_url: "https://drive.google.com/file/test"
    )

    client_calls = []
    admin_calls  = []

    ClientCalendarChannel.stub(:broadcast_to, ->(c, content) { client_calls << content }) do
      AdminNotificationsChannel.stub(:broadcast_to, ->(u, content) { admin_calls << content }) do
        arte.revised!
      end
    end

    assert_equal 1, client_calls.length
    assert_equal 1, admin_calls.length
    assert_equal 2, client_calls.first.scan(/<turbo-stream/).count,
                 "Cliente deve receber 2 turbo streams: chip e toast (summary removido do broadcast — CR-01)"
    assert_equal 2, admin_calls.first.scan(/<turbo-stream/).count,
                 "Admin deve receber 2 turbo streams: badge decremento e chip replace (D-04 Phase 20)"
  end

  test "revised! broadcast admin inclui replace do admin calendar chip" do
    assert User.exists?, "Este teste requer ao menos um User (fixture users.yml)"

    arte = Arte.create!(
      client: @client,
      scheduled_on: Date.current,
      platform: :instagram,
      media_type: :image,
      status: :change_requested,
      external_url: "https://drive.google.com/file/test_chip"
    )

    admin_calls = []

    ClientCalendarChannel.stub(:broadcast_to, ->(c, content) { }) do
      AdminNotificationsChannel.stub(:broadcast_to, ->(u, content) { admin_calls << content }) do
        arte.revised!
      end
    end

    assert_equal 1, admin_calls.length
    assert_match(/target="admin_calendar_chip_arte_\d+"/, admin_calls.first,
                 "revised! deve fazer broadcast ao admin com turbo-stream target admin_calendar_chip_arte_N")
  end

  test "revised! nao dispara broadcast quando update nao muda status para revised" do
    arte = Arte.create!(
      client: @client,
      scheduled_on: Date.current,
      platform: :instagram,
      media_type: :image,
      status: :pending,
      external_url: "https://drive.google.com/file/test2"
    )

    client_calls = []

    ClientCalendarChannel.stub(:broadcast_to, ->(c, content) { client_calls << content }) do
      arte.update!(title: "Novo titulo")
    end

    assert_empty client_calls
  end

  test "revised! nao dispara broadcast quando status muda mas nao para revised" do
    arte = Arte.create!(
      client: @client,
      scheduled_on: Date.current,
      platform: :instagram,
      media_type: :image,
      status: :change_requested,
      external_url: "https://drive.google.com/file/test3"
    )

    client_calls = []

    ClientCalendarChannel.stub(:broadcast_to, ->(c, content) { client_calls << content }) do
      arte.approved!
    end

    assert_empty client_calls
  end

  # --- fase 34: D-02 (volta para aprovação) e D-03 (bloqueio por divulgação) ---

  test "content_changed_for_approval? é true para caption, external_url e media_type" do
    arte = Arte.create!(
      client: @client, scheduled_on: Date.current, platform: :instagram, media_type: :image,
      external_url: "https://exemplo.com/a.jpg", status: :approved
    )
    refute arte.content_changed_for_approval?

    arte.title = "Só título"
    refute arte.content_changed_for_approval?

    arte.caption = "Nova"
    assert arte.content_changed_for_approval?
    arte.restore_attributes
    arte.external_url = "https://exemplo.com/b.jpg"
    assert arte.content_changed_for_approval?
    arte.restore_attributes
    arte.media_type = :video
    assert arte.content_changed_for_approval?
  end

  test "content_changed_for_approval? é true ao atribuir media_file" do
    arte = Arte.create!(
      client: @client, scheduled_on: Date.current, platform: :instagram, media_type: :image,
      external_url: "https://exemplo.com/a.jpg", status: :approved
    )

    arte.media_file = { io: file_fixture("sample.jpg").open, filename: "sample.jpg", content_type: "image/jpeg" }

    assert arte.content_changed_for_approval?
  end

  test "return_to_pending_if_content_changed só volta quando o conteúdo mudou e não salva" do
    arte = Arte.create!(
      client: @client, scheduled_on: Date.current, platform: :instagram, media_type: :image,
      external_url: "https://exemplo.com/a.jpg", status: :approved
    )

    arte.title = "Só título"
    assert_equal false, arte.return_to_pending_if_content_changed
    assert arte.approved?

    arte.caption = "Nova legenda"
    assert_equal true, arte.return_to_pending_if_content_changed
    assert arte.pending?
    assert arte.reload.approved?, "o método só atribui o status, não salva"
  end

  test "return_to_pending_if_content_changed não faz nada em arte já pending" do
    arte = Arte.create!(
      client: @client, scheduled_on: Date.current, platform: :instagram, media_type: :image,
      external_url: "https://exemplo.com/a.jpg"
    )

    arte.caption = "Nova"

    assert_equal false, arte.return_to_pending_if_content_changed
    assert arte.pending?
  end

  test "locked_by_divulgacao? é false sem divulgação ou só com canceladas e true com as demais" do
    arte = Arte.new(client: @client, scheduled_on: Date.current, platform: :instagram, media_type: :image, status: :approved)
    arte.media_file.attach(io: file_fixture("sample.jpg").open, filename: "sample.jpg", content_type: "image/jpeg")
    arte.save!
    refute arte.locked_by_divulgacao?

    instance = @client.create_whatsapp_instance!(
      instance_name: WhatsappInstance.evolution_name_for(@client),
      connection_state: :connected, groups_synced_at: Time.current
    )
    group = instance.whatsapp_groups.create!(remote_jid: "arte-model@g.us", subject: "G", active: true, synced_at: Time.current)
    divulgacao = @client.divulgacoes.create!(
      arte: arte, scheduled_for: 3.days.from_now,
      divulgacao_grupos: [ DivulgacaoGrupo.new(whatsapp_group: group, group_name: "G", remote_jid: group.remote_jid) ]
    )
    assert arte.locked_by_divulgacao?

    divulgacao.cancelar!
    refute arte.locked_by_divulgacao?

    %w[agendada em_andamento concluida].each do |status|
      divulgacao.update_column(:status, Divulgacao.statuses.fetch(status))
      assert arte.locked_by_divulgacao?, "status #{status} deveria bloquear"
    end
  end
end
