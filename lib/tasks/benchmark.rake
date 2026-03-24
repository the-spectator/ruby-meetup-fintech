namespace :benchmark do
  require "get_process_mem"

  task :memory_profiler, [:mode] => :environment do |_t, args|
    require "memory_profiler"

    mode = args[:mode].to_s.downcase

    klass = mode == "optimized" ? OptimizedLedgerExportJob : LedgerExportJob

    report = MemoryProfiler.report do
      klass.perform_now(10_000)
    end

    report.pretty_print(to_file: Rails.root.join("log", "memory_profiler_report.txt"))
    puts "Memory profiler report saved to logs/memory_profiler_report.txt"
  end

  task :csv_write, [:mode,:limit] => :environment do |_t, args|
    mode = args[:mode].to_s.downcase
    limit = args[:limit].nil? ? nil : args[:limit].to_i

    klass = mode == "optimized" ? OptimizedLedgerExportJob : LedgerExportJob

    puts({mode: mode, limit: limit})

    print_usage_before_and_after do
      klass.perform_now(limit)
    end
  end

  task :csv_read, [:mode] => :environment do |_t, args|

    doc = ExportedDocument.last
    BATCH_SIZE = 1000

    mode = args[:mode].to_s.downcase

    puts({mode:})

    optimized = ->(doc) {
      doc.file.open do |file|
        CSV.open(file.path, headers: true).lazy.each_slice(BATCH_SIZE) do |rows|
          process_batch(rows.map { |r| r["id"].to_i })
        end
      end
    }

    most_optimized = ->(doc) {
      doc.file.open do |file|
        csv = CSV.new(file, headers: true)

        csv.each_slice(BATCH_SIZE) do |rows|
          process_batch(rows.map { |r| r["id"].to_i })
        end
      end
    }

    unoptimized = ->(doc) {
      content = doc.file.download

      CSV.parse(content, headers: true).each_slice(BATCH_SIZE) do |rows|
        process_batch(rows.map { |r| r["id"].to_i })
      end
    }

    what_to_run =
      case mode
      when "optimized"
        optimized
      when "most_optimized"
        most_optimized
      else
        unoptimized
      end

    mod = Module.new { extend ActiveSupport::NumberHelper }
    puts("size of the file: #{mod.number_to_human_size(doc.file.blob.byte_size)}")
    print_usage_before_and_after { what_to_run.call(doc) }
  end

  task :archival, [:mode] => :environment do |_t, args|
    BATCH_SIZE = 1000

    mode = args[:mode].to_s.downcase

    puts({mode:})

    optimized = ->() {
      puts("Rows to be deleted: #{LedgerEntry.where(created_at: ...4.years.ago).count}")
      relation = LedgerEntry.where(created_at: ...4.years.ago)
      while BATCH_SIZE <= relation.limit(BATCH_SIZE).delete_all
      end
    }

    unoptimized = ->() {
      puts("Rows to be deleted: #{LedgerEntry.where(created_at: 4.years.ago...).count}")
      LedgerEntry.where(created_at: 4.years.ago...).in_batches(of: BATCH_SIZE).delete_all
    }

    # DB_PORT=5433 be rails "benchmark:archival[optimized]"
    # {mode: "optimized"}
    # Start memory usage: 118.3125MB
    # Rows to be deleted: 500000
    # End memory usage: 127.84375MB
    # Time taken: 0m 11s 788ms

#     ❱ DB_PORT=5433 be rails "benchmark:archival[unoptimized]"
# {mode: "unoptimized"}
# Start memory usage: 116.921875MB
# Rows to be deleted: 500000
# End memory usage: 143.453125MB
# Time taken: 0m 07s 952ms

    what_to_run = mode == "optimized" ?  optimized : unoptimized

    print_usage_before_and_after { what_to_run.call }
  end
end

def print_usage_before_and_after
  print_usage("Start")
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  yield
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  print_usage("End")
  puts format("Time taken: %dm %02ds %03dms",
    elapsed / 60,
    elapsed % 60,
    (elapsed % 1) * 1000)
end

def print_usage(label)
  puts "#{label} memory usage: #{GetProcessMem.new.mb}MB"
end

def process_batch(ids)
  LedgerEntry.where(id: ids).count
end
