require "csv"
require "get_process_mem"

class LedgerExportJob < ApplicationJob
  queue_as :exports

  BATCH_SIZE = 1_000

  def perform(rows = nil)
    doc = ExportedDocument.create!(
      name: "ledger_export_#{Time.current.strftime('%Y%m%d_%H%M%S')}.csv",
      status: "processing",
      content_type: "text/csv"
    )

    mem = GetProcessMem.new

    headers = %w[
      id uuid amount admin_fee status reference_number
      remarks user_id promo_code_id success_at
      metadata created_at updated_at
    ]

    rows_processed = 0

    # Intentionally naive in-memory build — the full CSV string grows in the heap.
    # This is the demo: RSS climbs visibly as rows accumulate.
    csv_string = CSV.generate(headers: true) do |csv|
      csv << headers

      LedgerEntry.in_batches(of: BATCH_SIZE).each_record do |entry|
        csv << [
          entry.id,
          entry.uuid,
          entry.amount,
          entry.admin_fee,
          entry.status,
          entry.reference_number,
          entry.remarks,
          entry.user_id,
          entry.promo_code_id,
          entry.success_at,
          entry.metadata&.to_json,
          entry.created_at,
          entry.updated_at
        ]

        rows_processed += 1

        if (rows_processed % BATCH_SIZE).zero?
          rss_bytes = mem.bytes.to_i
          SIDEKIQ_RSS_GAUGE.set(rss_bytes)
          EXPORT_ROWS_COUNTER.increment(by: BATCH_SIZE)
          Rails.logger.info "[LedgerExportJob] rows=#{rows_processed} rss=#{(rss_bytes / 1_048_576.0).round(1)}MB"
        end

        if rows && rows_processed >= rows
          break
        end
      end
    end

    # Final flush for any remainder rows
    SIDEKIQ_RSS_GAUGE.set(mem.bytes.to_i)
    remainder = rows_processed % BATCH_SIZE
    EXPORT_ROWS_COUNTER.increment(by: remainder) if remainder > 0

    doc.file.attach(
      io: StringIO.new(csv_string),
      filename: doc.name,
      content_type: "text/csv"
    )
    doc.update!(status: "complete")

    Rails.logger.info "[LedgerExportJob] done — #{rows_processed} rows, final RSS #{(mem.bytes.to_i / 1_048_576.0).round(1)}MB"
  end
end
