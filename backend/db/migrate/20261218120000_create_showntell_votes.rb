class CreateShowntellVotes < ActiveRecord::Migration[8.1]
  def change
    create_table :showntell_votes do |t|
      t.integer :user_id, null: false
      t.integer :project_id, null: false
      t.timestamps
    end
    add_index :showntell_votes, [:user_id, :project_id], unique: true
    add_index :showntell_votes, :project_id
  end
end
