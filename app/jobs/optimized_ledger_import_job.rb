require "csv"
require "get_process_mem"

class OptimizedLedgerImportJob < ApplicationJob
  queue_as :exports

  BATCH_SIZE = 1_000

  def perform(exported_document_id)
    doc = ExportedDocument.find(exported_document_id)
    mem = GetProcessMem.new
    rows_processed = 0

    # Optimized: opens the file as a stream via Active Storage, never loading
    # the full content into memory. CSV.open returns an Enumerator, .lazy
    # defers row materialization, and each_slice batches rows for bulk touch.
    # RSS stays flat — only one slice lives in the heap at a time.
    doc.file.open do |file|
      CSV.open(file.path, headers: true).lazy.each_slice(BATCH_SIZE) do |rows|
        touch_batch(rows.map { |r| r["id"].to_i })
        rows_processed += rows.size

        IMPORT_RSS_GAUGE.set(mem.bytes.to_i)
        IMPORT_ROWS_COUNTER.increment(by: rows.size)
        Rails.logger.info "[OptimizedLedgerImportJob] rows=#{rows_processed} rss=#{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"
      end
    end

    doc.update!(status: "imported")
    Rails.logger.info "[OptimizedLedgerImportJob] done — #{rows_processed} rows touched, final RSS #{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"
  end

  private

  def touch_batch(ids)
    LedgerEntry.where(id: ids).update_all(updated_at: Time.current)
  end
end
