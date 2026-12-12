class RenameDefaultAgencyName < ActiveRecord::Migration[8.1]
  def up
    change_column_default :users, :agency_name, from: "Ilha Criativa", to: "Calendário de Divulgações"
    execute "UPDATE users SET agency_name = 'Calendário de Divulgações' WHERE agency_name = 'Ilha Criativa'"
  end

  def down
    change_column_default :users, :agency_name, from: "Calendário de Divulgações", to: "Ilha Criativa"
  end
end
