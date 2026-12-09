class CreateCommunityGoals < ActiveRecord::Migration[8.1]
  def change
    create_table :community_goals do |t|
      t.text :reward, null: false
      t.datetime :ends_at, null: false
      t.float :target_hours
      t.integer :target_projects
      t.timestamps
    end
  end
end
