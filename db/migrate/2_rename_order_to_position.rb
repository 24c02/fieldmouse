class RenameOrderToPosition < ActiveRecord::Migration[8.0]
  def change
    rename_column :profile_sections, :order, :position
    rename_column :profile_fields, :order, :position
  end
end

