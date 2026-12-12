require "test_helper"

# Whatsapp::GroupSelection (fase 34, D-10/D-11): escolha de grupos para divulgacao, tudo ou nada,
# escopada na instancia do cliente e so entre os grupos ativos. WR-03 do 34-REVIEW: as linhas sao
# travadas e o resultado confere pelo mesmo conjunto, entao uma desativacao concorrente do sync
# nunca deixa o lote aplicado pela metade.
class Whatsapp::GroupSelectionTest < ActiveSupport::TestCase
  setup do
    @client = Client.create!(name: "Cliente GroupSelection", password: "senha1234", password_confirmation: "senha1234")
    @instance = WhatsappInstance.create!(
      client: @client, instance_name: WhatsappInstance.evolution_name_for(@client),
      token: "test-token", connection_state: :connected
    )
    @a = create_group("a@g.us", "A", selected: false)
    @b = create_group("b@g.us", "B", selected: true)
    @selection = Whatsapp::GroupSelection.new(@instance)
  end

  test "marca e desmarca na mesma chamada e devolve os grupos afetados na ordem do admin" do
    groups = @selection.apply(selected_ids: [ @a.id ], unselected_ids: [ @b.id ])

    assert_equal [ @a.id, @b.id ], groups.map(&:id)
    assert @a.reload.selected
    assert_not @b.reload.selected
  end

  test "trava as linhas com FOR UPDATE antes de gravar" do
    consultas = []
    assinatura = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      sql = payload[:sql]
      consultas << sql if sql.include?('"whatsapp_groups"') && (sql.start_with?("SELECT") || sql.start_with?("UPDATE"))
    end

    begin
      @selection.apply(selected_ids: [ @a.id ])
    ensure
      ActiveSupport::Notifications.unsubscribe(assinatura)
    end

    lock  = consultas.index { |q| q.include?("FOR UPDATE") }
    grava = consultas.index { |q| q.start_with?("UPDATE") }
    assert lock, "a selecao nao travou as linhas dos grupos"
    assert lock < grava, "o FOR UPDATE precisa vir antes do UPDATE"
  end

  test "id fora do escopo (outro cliente, inativo, inexistente) levanta RecordNotFound e nada muda" do
    outro = Client.create!(name: "Outro GroupSelection", password: "senha1234", password_confirmation: "senha1234")
    outra_instance = WhatsappInstance.create!(
      client: outro, instance_name: WhatsappInstance.evolution_name_for(outro),
      token: "test-token-2", connection_state: :connected
    )
    alheio = outra_instance.whatsapp_groups.create!(remote_jid: "x@g.us", subject: "X", active: true, synced_at: Time.current)
    inativo = create_group("i@g.us", "I", selected: true, active: false)

    [ alheio.id, inativo.id, 0 ].each do |id|
      assert_raises(ActiveRecord::RecordNotFound) { @selection.apply(selected_ids: [ @a.id ], unselected_ids: [ @b.id, id ]) }
    end
    assert_not @a.reload.selected, "tudo ou nada"
    assert @b.reload.selected
  end

  test "grupo desativado pelo sync entre a conferencia e a gravacao desfaz o lote inteiro (WR-03)" do
    # Simula o GroupSynchronizer em outra conexao: logo depois da consulta que trava/confere os
    # grupos, o grupo B some da Evolution. O update_all escopado em ativos pularia B e o lote
    # voltaria 200 pela metade; agora o numero de linhas gravadas diverge, levanta e desfaz o de A.
    desativou = false
    assinatura = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      next if desativou || !payload[:sql].include?("FOR UPDATE")
      desativou = true
      WhatsappGroup.where(id: @b.id).update_all(active: false)
    end

    begin
      assert_raises(ActiveRecord::RecordNotFound) do
        @selection.apply(selected_ids: [ @a.id ], unselected_ids: [ @b.id ])
      end
    ensure
      ActiveSupport::Notifications.unsubscribe(assinatura)
    end

    assert desativou, "o hook de corrida nao disparou"
    assert_not @a.reload.selected, "a marcacao de A precisa ser desfeita junto"
    assert @b.reload.selected
  end

  test "ids repetidos nas listas contam uma vez e id nas duas listas e erro de programacao" do
    @selection.apply(selected_ids: [ @a.id, @a.id ])
    assert @a.reload.selected

    assert_raises(ArgumentError) { @selection.apply(selected_ids: [ @a.id ], unselected_ids: [ @a.id ]) }
  end

  private

  def create_group(jid, subject, selected:, active: true)
    @instance.whatsapp_groups.create!(
      remote_jid: jid, subject: subject, active: active, selected: selected, synced_at: Time.current
    )
  end
end
