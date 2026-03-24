class CreateIndexOnLedgerEntryCreatedAt < ActiveRecord::Migration[8.1]
  def change
    add_index :ledger_entries, :created_at
  end
end
