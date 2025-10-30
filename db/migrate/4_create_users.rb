class CreateUsers < ActiveRecord::Migration[8.0]
  def change
    create_table :users do |t|
      t.string :slack_id, null: false
      t.string :from_slack_id
      t.string :to_slack_id
      t.json :profile_data
      
      t.timestamps
      
      t.index :slack_id, unique: true
      t.index :from_slack_id
      t.index :to_slack_id
    end
  end
end
