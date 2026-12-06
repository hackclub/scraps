class CreateRaffleTicketAdjustments < ActiveRecord::Migration[8.1]
  def change
    create_table :raffle_ticket_adjustments do |t|
      t.integer :user_id, null: false
      t.integer :amount, null: false
      t.text :reason, null: false
      t.integer :given_by
      t.datetime :created_at, null: false, default: -> { "NOW()" }
    end
    add_index :raffle_ticket_adjustments, :user_id
  end
end
