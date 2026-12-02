class AddHqToShopItems < ActiveRecord::Migration[8.1]
  HQ_ITEM_IDS = [19, 21, 22, 23, 24, 28, 29, 30, 31, 32, 33, 38, 61, 63, 65, 67].freeze

  def up
    add_column :shop_items, :hq, :boolean, null: false, default: false
    execute <<~SQL
      UPDATE shop_items SET hq = true
      WHERE id IN (#{HQ_ITEM_IDS.join(',')})
         OR category ~* '(^|,)\\s*(merch|shirt|hoodie)\\s*(,|$)'
    SQL
  end

  def down
    remove_column :shop_items, :hq
  end
end
