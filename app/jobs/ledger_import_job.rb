require "csv"
require "get_process_mem"

class LedgerImportJob < ApplicationJob
  queue_as :exports

  BATCH_SIZE = 1_000

  def perform(exported_document_id)
    doc = ExportedDocument.find(exported_document_id)
    mem = GetProcessMem.new
    rows_processed = 0

    # Unoptimized: downloads the entire file into a Ruby String first,
    # then parses the whole thing into memory before touching any records.
    # RSS climbs steeply — full CSV string + full parsed CSV object live
    # in the heap at the same time.
    content = doc.file.download
    IMPORT_RSS_GAUGE.set(mem.bytes.to_i)
    Rails.logger.info "[LedgerImportJob] file downloaded (#{(content.bytesize / 1_048_576.0).round(1)}MB string) rss=#{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"

    CSV.parse(content, headers: true).each_slice(BATCH_SIZE) do |rows|
      touch_batch(rows.map { |r| r["id"].to_i })
      rows_processed += rows.size

      IMPORT_RSS_GAUGE.set(mem.bytes.to_i)
      IMPORT_ROWS_COUNTER.increment(by: rows.size)
      Rails.logger.info "[LedgerImportJob] rows=#{rows_processed} rss=#{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"
    end

    doc.update!(status: "imported")
    Rails.logger.info "[LedgerImportJob] done — #{rows_processed} rows touched, final RSS #{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"
  end

  private

  def touch_batch(ids)
    LedgerEntry.where(id: ids).update_all(updated_at: Time.current)
  end
end
