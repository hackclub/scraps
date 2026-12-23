class AddLaterReasonToShopOrders < ActiveRecord::Migration[8.1]
  def change
    add_column :shop_orders, :later_reason, :text
  end
end
