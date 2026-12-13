# frozen_string_literal: true

# Fase 34 (D-10): `active` continua significando "o grupo ainda existe na Evolution";
# `selected` passa a significar "escolhido para divulgacao". O default true deixa todos os
# grupos que ja existem escolhidos (o comportamento atual nao muda); grupos novos trazidos
# pelo sync entram desmarcados, o que o Whatsapp::GroupSynchronizer garante no INSERT.
class AddSelectedToWhatsappGroups < ActiveRecord::Migration[8.1]
  def change
    add_column :whatsapp_groups, :selected, :boolean, default: true, null: false
  end
end
