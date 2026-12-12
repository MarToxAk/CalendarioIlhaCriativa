# D-08 (fase 34): origem da resposta de aprovação. 0 = client (portal do cliente e todo o
# histórico anterior), 1 = ai (API de IA). Uma coluna barata e reversível.
class AddSourceToApprovalResponses < ActiveRecord::Migration[8.1]
  def change
    add_column :approval_responses, :source, :integer, default: 0, null: false
  end
end
