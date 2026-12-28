class AddDeadlineOverridesToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :allow_ship, :boolean, default: false, null: false
    add_column :users, :allow_shop, :boolean, default: false, null: false
  end
end
