class AddRestoredAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :restored_at, :datetime
  end
end
