class AddFromToWorkspaceIds < ActiveRecord::Migration[8.0]
  def change
    # Add separate ID columns for FROM and TO workspaces
    add_column :profile_sections, :from_slack_id, :string
    add_column :profile_sections, :to_slack_id, :string
    
    add_column :profile_fields, :from_slack_id, :string
    add_column :profile_fields, :from_legacy_field_id, :string
    add_column :profile_fields, :to_slack_id, :string
    add_column :profile_fields, :to_legacy_field_id, :string
    
    # Add indexes
    add_index :profile_sections, :from_slack_id
    add_index :profile_sections, :to_slack_id
    add_index :profile_fields, :from_slack_id
    add_index :profile_fields, :to_slack_id
    
    # Migrate existing data to from_slack_id (assuming current data is FROM workspace)
    reversible do |dir|
      dir.up do
        execute <<-SQL
          UPDATE profile_sections SET from_slack_id = slack_id;
          UPDATE profile_fields SET from_slack_id = slack_id, from_legacy_field_id = legacy_field_id;
        SQL
      end
    end
  end
end
