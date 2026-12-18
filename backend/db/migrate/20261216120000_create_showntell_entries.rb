class CreateShowntellEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :showntell_entries do |t|
      t.integer :user_id, null: false
      t.integer :project_id
      t.timestamps
    end
    add_index :showntell_entries, :user_id, unique: true
    add_index :showntell_entries, :project_id
  end
end
