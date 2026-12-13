# frozen_string_literal: true

require "test_helper"

# Aprovação pela API de IA (fase 34, D-05..D-08): POST/GET /api/v1/ai/artes/:arte_id/approval_responses.
class Api::V1::Ai::ApprovalResponsesControllerTest < ActionDispatch::IntegrationTest
  AI_API_KEY = "ak_test_#{SecureRandom.hex(8)}"

  setup do
    @original_ai_key = ENV["AI_API_KEY"]
    ENV["AI_API_KEY"] = AI_API_KEY
    Rack::Attack.cache.store.clear if defined?(Rack::Attack)
    @auth_headers = {
      "Authorization" => "Bearer #{AI_API_KEY}",
      "Content-Type"  => "application/json"
    }

    # Admin necessário para os broadcasts do model (User.order(:id).first), como no teste do portal.
    User.find_or_create_by!(email_address: "admin@calendario-divulgacoes.example") do |u|
      u.password              = "SenhaSegura123!"
      u.password_confirmation = "SenhaSegura123!"
    end

    @client = Client.create!(name: "Cliente AI Aprovacao", password: "SenhaIA123!", active: true)
    @arte = create_arte!(status: :pending)
  end

  teardown do
    ENV["AI_API_KEY"] = @original_ai_key
  end

  # --- POST ------------------------------------------------------------------

  test "POST approved em arte pending retorna 201 com source ai (D-05, D-08)" do
    assert_difference "ApprovalResponse.count", 1 do
      post_response(@arte, decision: "approved")
    end

    assert_equal 201, response.status
    body = response.parsed_body
    assert_equal [], body["errors"]
    data = body["data"]
    assert_equal %w[arte_id arte_status comment created_at decision id responded_at source], data.keys.sort
    assert_equal "approved", data["decision"]
    assert_equal "ai", data["source"]
    assert_equal "approved", data["arte_status"]
    assert_equal @arte.id, data["arte_id"]
    assert @arte.reload.approved?
    assert ApprovalResponse.find(data["id"]).source_ai?
  end

  test "POST change_requested com comment retorna 201 e leva a arte para change_requested" do
    post_response(@arte, decision: "change_requested", comment: "Trocar a cor do título")

    assert_equal 201, response.status
    assert_equal "Trocar a cor do título", response.parsed_body.dig("data", "comment")
    assert_equal "change_requested", response.parsed_body.dig("data", "arte_status")
    assert @arte.reload.change_requested?
  end

  test "POST em arte revised é aceito (arte_must_be_pending do model)" do
    arte = create_arte!(status: :revised)

    post_response(arte, decision: "approved")

    assert_equal 201, response.status
    assert arte.reload.approved?
  end

  test "POST em arte approved retorna 422 com field arte e não cria resposta" do
    arte = create_arte!(status: :approved)

    assert_no_difference "ApprovalResponse.count" do
      post_response(arte, decision: "approved")
    end

    assert_equal 422, response.status
    error = response.parsed_body.dig("errors", 0)
    assert_equal "validation_error", error["code"]
    assert_equal "arte", error["field"]
    assert arte.reload.approved?
  end

  test "POST sem decision ou com decision inválida retorna 400" do
    [ {}, { decision: "maybe" }, { decision: [ "approved" ] }, { decision: "" } ].each do |body|
      assert_no_difference "ApprovalResponse.count" do
        post_response(@arte, **body)
      end

      assert_equal 400, response.status, body.inspect
      assert_equal "bad_request", response.parsed_body.dig("errors", 0, "code")
    end
    assert @arte.reload.pending?
  end

  test "POST em arte inexistente retorna 404" do
    post "/api/v1/ai/artes/0/approval_responses", params: { decision: "approved" }.to_json, headers: @auth_headers

    assert_equal 404, response.status
  end

  test "POST sem chave retorna 401 e não cria resposta" do
    assert_no_difference "ApprovalResponse.count" do
      post "/api/v1/ai/artes/#{@arte.id}/approval_responses",
           params:  { decision: "approved" }.to_json,
           headers: { "Content-Type" => "application/json" }
    end

    assert_equal 401, response.status
    assert @arte.reload.pending?
  end

  test "POST ignora source enviado no corpo e grava sempre ai" do
    post_response(@arte, decision: "approved", source: "client")

    assert_equal 201, response.status
    assert_equal "ai", response.parsed_body.dig("data", "source")
  end

  test "POST dispara o broadcast do model para o admin (D-05)" do
    chamadas = []

    AdminNotificationsChannel.stub(:broadcast_to, ->(_admin, content) { chamadas << content }) do
      post_response(@arte, decision: "approved")
    end

    assert_equal 201, response.status
    assert_equal 1, chamadas.size
  end

  # --- GET -------------------------------------------------------------------

  test "GET lista o histórico em ordem decrescente de criação com source" do
    primeira = @arte.approval_responses.create!(decision: :change_requested, comment: "ajustar", created_at: 2.days.ago)
    @arte.revised!
    segunda = @arte.approval_responses.create!(decision: :approved, source: :ai, created_at: 1.day.ago)

    get "/api/v1/ai/artes/#{@arte.id}/approval_responses", headers: @auth_headers

    assert_equal 200, response.status
    body = response.parsed_body
    assert_equal [ segunda.id, primeira.id ], body["data"].map { |r| r["id"] }
    assert_equal %w[ai client], body["data"].map { |r| r["source"] }
    assert_equal "approved", body.dig("meta", "arte_status")
    assert_equal [], body["errors"]
  end

  test "GET de arte sem respostas devolve lista vazia" do
    get "/api/v1/ai/artes/#{@arte.id}/approval_responses", headers: @auth_headers

    assert_equal 200, response.status
    assert_equal [], response.parsed_body["data"]
    assert_equal "pending", response.parsed_body.dig("meta", "arte_status")
  end

  test "GET em arte inexistente retorna 404 e sem chave retorna 401" do
    get "/api/v1/ai/artes/0/approval_responses", headers: @auth_headers
    assert_equal 404, response.status

    get "/api/v1/ai/artes/#{@arte.id}/approval_responses", headers: { "Content-Type" => "application/json" }
    assert_equal 401, response.status
  end

  # --- ciclo completo (D-06) ---------------------------------------------------

  test "reaprovar: approved -> PATCH caption -> pending -> POST approved -> approved com 2 respostas (D-06)" do
    post_response(@arte, decision: "approved")
    assert_equal 201, response.status

    patch "/api/v1/ai/artes/#{@arte.id}", params: { caption: "Legenda revisada" }.to_json, headers: @auth_headers
    assert_equal 200, response.status
    assert_equal "pending", response.parsed_body.dig("data", "status")

    post_response(@arte, decision: "approved")
    assert_equal 201, response.status
    assert_equal "approved", response.parsed_body.dig("data", "arte_status")

    assert @arte.reload.approved?
    assert_equal 2, @arte.approval_responses.count
    assert_equal %w[ai ai], @arte.approval_responses.map(&:source)
  end

  test "pedido de alteração -> mark_revised -> approved pela IA" do
    post_response(@arte, decision: "change_requested", comment: "ajustar")
    post "/api/v1/ai/artes/#{@arte.id}/mark_revised", headers: @auth_headers
    assert_equal 200, response.status
    assert_equal "revised", response.parsed_body.dig("data", "status")

    post_response(@arte, decision: "approved")

    assert_equal 201, response.status
    assert @arte.reload.approved?
  end

  private

  def post_response(arte, **body)
    post "/api/v1/ai/artes/#{arte.id}/approval_responses", params: body.to_json, headers: @auth_headers
  end

  def create_arte!(status:)
    Arte.create!(
      title:        "Arte de aprovação",
      scheduled_on: Date.current,
      platform:     :instagram,
      media_type:   :image,
      external_url: "https://example.com/#{SecureRandom.hex(4)}.jpg",
      client:       @client,
      status:       status
    )
  end
end
