class CreateExportedDocuments < ActiveRecord::Migration[8.1]
  def change
    create_table :exported_documents do |t|
      t.string :name
      t.string :status
      t.string :content_type

      t.timestamps
    end
  end
end
