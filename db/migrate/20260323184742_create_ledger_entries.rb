class CreateLedgerEntries < ActiveRecord::Migration[8.1]
  def change
    create_table :ledger_entries do |t|
      t.string :uuid
      t.decimal :amount
      t.bigint :user_id
      t.string :status
      t.text :remarks
      t.decimal :admin_fee
      t.jsonb :payload
      t.string :reference_number
      t.timestamp :success_at
      t.jsonb :metadata
      t.bigint :promo_code_id

      t.timestamps
    end
  end
end
