require "test_helper"

# DI com fake client respondendo a fetch_groups(name, api_key:) — sem rede, sem
# Evolution::Client real. Cobre o caminho feliz (Task 1) + desativação/guard
# (Task 2, GRUPO-05).
class Whatsapp::GroupSynchronizerTest < ActiveSupport::TestCase
  class FakeEvolutionClient
    attr_reader :calls

    def initialize(groups_by_call)
      @groups_by_call = groups_by_call
      @calls = 0
    end

    def fetch_groups(_instance_name, api_key:)
      @calls += 1
      @groups_by_call[@calls - 1] || []
    end
  end

  def setup
    @client = Client.create!(
      name: "Test GroupSync",
      password: "senha1234",
      password_confirmation: "senha1234"
    )
    @instance = WhatsappInstance.create!(
      client: @client,
      instance_name: WhatsappInstance.evolution_name_for(@client),
      token: "test-token",
      connection_state: :connected
    )
  end

  def group(id, subject: "Grupo #{id}", announce: false)
    { "id" => "#{id}@g.us", "subject" => subject, "announce" => announce }
  end

  # --- (a) 1º lote insere N linhas ativas -----------------------------------
  test "first batch inserts active rows" do
    fake = FakeEvolutionClient.new([ [ group(1), group(2), group(3) ] ])
    result = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert result.ok
    assert_equal 3, result.count
    assert_equal 3, @instance.whatsapp_groups.active_groups.count
  end

  # --- (b) re-run com a mesma lista é no-op em active -----------------------
  test "re-run with unchanged list does not deactivate anything" do
    payload = [ group(1), group(2), group(3) ]
    fake = FakeEvolutionClient.new([ payload, payload ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)

    synchronizer.call
    synchronizer.call

    assert_equal 3, @instance.whatsapp_groups.active_groups.count
    assert_equal 0, @instance.whatsapp_groups.inactive_groups.count
  end

  # --- (c) grupo ausente do 2º lote vira active:false e continua existindo --
  test "group missing from second batch is deactivated but not deleted" do
    fake = FakeEvolutionClient.new([
      [ group(1), group(2), group(3) ],
      [ group(1), group(2) ]
    ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)

    synchronizer.call
    synchronizer.call

    vanished = @instance.whatsapp_groups.find_by(remote_jid: "3@g.us")
    assert WhatsappGroup.exists?(vanished.id)
    refute vanished.reload.active?
    assert_equal [ "3@g.us" ], @instance.whatsapp_groups.where(active: false).pluck(:remote_jid)
  end

  # --- (d) raw = [] -> todas as linhas ativas viram inativas ---------------
  test "empty batch deactivates everything and stamps groups_synced_at without crashing" do
    fake = FakeEvolutionClient.new([ [ group(1), group(2) ], [] ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)

    synchronizer.call
    first_synced_at = @instance.reload.groups_synced_at
    result = synchronizer.call

    assert result.ok
    assert_equal 0, @instance.whatsapp_groups.active_groups.count
    assert @instance.reload.groups_synced_at > first_synced_at
  end

  # --- (e) instância disconnected -> guard, sem HTTP ------------------------
  test "disconnected instance aborts before any HTTP call" do
    @instance.update!(connection_state: :disconnected)
    fake = FakeEvolutionClient.new([ [ group(1) ] ])

    result = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert_equal false, result.ok
    assert_equal :not_connected, result.reason
    assert_equal "not_connected", @instance.reload.groups_sync_error
    assert_equal "sync_error", @instance.groups_sync_state
    assert_equal 0, fake.calls
  end

  # --- (f) invariante: todo whatsapp_group resolve para um client ----------
  test "every created whatsapp_group resolves to a client via its instance" do
    fake = FakeEvolutionClient.new([ [ group(1) ] ])
    Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert_equal WhatsappGroup.count, WhatsappGroup.joins(whatsapp_instance: :client).count
  end

  # --- (g) elemento não-Hash no array não crasha (27-REVIEW.md WR-2) --------
  test "malformed non-Hash element in groups array is skipped instead of raising" do
    fake = FakeEvolutionClient.new([ [ group(1), nil, group(2) ] ])

    result = nil
    assert_nothing_raised do
      result = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call
    end

    assert result.ok
    assert_equal 2, result.count
    assert_equal %w[1@g.us 2@g.us], @instance.whatsapp_groups.active_groups.order(:remote_jid).pluck(:remote_jid)
  end

  # --- (h) regressão D-05: instância SEM irmãs faz exatamente 1 fetch (fase 31) ---
  test "instance without siblings behaves byte-identically to pre-D-05 (fake.calls == 1)" do
    fake = FakeEvolutionClient.new([ [ group(1), group(2), group(3) ] ])
    result = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert result.ok
    assert_equal 1, fake.calls
    assert_equal 3, result.count
    assert_equal 3, @instance.whatsapp_groups.active_groups.count
    assert @instance.reload.groups_synced_at.present?
    assert_equal "idle", @instance.groups_sync_state
  end

  # --- (i) fan-out D-05: 2 irmãs, 1 fetch, N upserts locais (fase 31) -------
  test "sibling fan-out: shared instance_name does 1 fetch_groups and populates both siblings' caches with the same groups_synced_at" do
    client2 = Client.create!(
      name: "Test GroupSync Irmão",
      password: "senha1234",
      password_confirmation: "senha1234"
    )
    instance2 = WhatsappInstance.create!(
      client: client2,
      instance_name: @instance.instance_name,
      token: @instance.token,
      connection_state: :connected
    )

    fake = FakeEvolutionClient.new([ [ group(1), group(2) ] ])
    result = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert result.ok
    assert_equal 1, fake.calls
    assert_equal %w[1@g.us 2@g.us], @instance.whatsapp_groups.active_groups.order(:remote_jid).pluck(:remote_jid)
    assert_equal %w[1@g.us 2@g.us], instance2.whatsapp_groups.active_groups.order(:remote_jid).pluck(:remote_jid)
    # cada irmã tem suas próprias linhas, escopadas ao próprio whatsapp_instance_id
    assert_equal [ @instance.id ], @instance.whatsapp_groups.pluck(:whatsapp_instance_id).uniq
    assert_equal [ instance2.id ], instance2.whatsapp_groups.pluck(:whatsapp_instance_id).uniq
    assert_equal @instance.reload.groups_synced_at, instance2.reload.groups_synced_at
  end

  # --- fase 34 (D-10): sync traz grupos novos desmarcados e nunca sobrescreve a escolha ---
  test "first batch inserts new groups with selected false" do
    fake = FakeEvolutionClient.new([ [ group(1), group(2) ] ])
    Whatsapp::GroupSynchronizer.new(@instance, client_api: fake).call

    assert_equal [ false, false ], @instance.whatsapp_groups.order(:remote_jid).map(&:selected)
    assert_equal 0, @instance.whatsapp_groups.available_for_divulgacao.count
  end

  test "re-sync never overwrites the selection of known groups" do
    payload = [ group(1), group(2) ]
    fake = FakeEvolutionClient.new([ payload, payload ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)
    synchronizer.call
    escolhido = @instance.whatsapp_groups.find_by!(remote_jid: "1@g.us")
    desmarcado = @instance.whatsapp_groups.find_by!(remote_jid: "2@g.us")
    escolhido.update!(selected: true)

    synchronizer.call

    assert escolhido.reload.selected
    assert_not desmarcado.reload.selected
  end

  test "a group that disappeared and came back keeps its previous selection" do
    fake = FakeEvolutionClient.new([ [ group(1), group(2) ], [ group(2) ], [ group(1), group(2) ] ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)
    synchronizer.call
    escolhido = @instance.whatsapp_groups.find_by!(remote_jid: "1@g.us")
    escolhido.update!(selected: true)

    synchronizer.call
    assert_not escolhido.reload.active
    assert escolhido.selected

    synchronizer.call
    assert escolhido.reload.active
    assert escolhido.selected, "reativar nao pode limpar a escolha"
  end

  test "sync still refreshes subject and announce of known groups" do
    fake = FakeEvolutionClient.new([ [ group(1, subject: "Antigo") ], [ group(1, subject: "Novo", announce: true) ] ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)
    synchronizer.call
    synchronizer.call

    g = @instance.whatsapp_groups.find_by!(remote_jid: "1@g.us")
    assert_equal "Novo", g.subject
    assert g.announce
  end

  test "sibling instances receive new groups unselected and keep their own selection" do
    client2 = Client.create!(name: "Test GroupSync Irmão Sel", password: "senha1234", password_confirmation: "senha1234")
    instance2 = WhatsappInstance.create!(
      client: client2, instance_name: @instance.instance_name, token: @instance.token, connection_state: :connected
    )
    fake = FakeEvolutionClient.new([ [ group(1) ], [ group(1), group(2) ] ])
    synchronizer = Whatsapp::GroupSynchronizer.new(@instance, client_api: fake)
    synchronizer.call
    instance2.whatsapp_groups.find_by!(remote_jid: "1@g.us").update!(selected: true)

    synchronizer.call

    assert_equal [ false, false ], @instance.whatsapp_groups.order(:remote_jid).map(&:selected)
    assert_equal [ true, false ], instance2.whatsapp_groups.order(:remote_jid).map(&:selected)
  end
end
