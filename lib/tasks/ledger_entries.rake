require "csv"
require "parallel"

LEDGER_COPY_COLUMNS = %w[
  uuid amount user_id status remarks admin_fee reference_number
  success_at promo_code_id payload metadata created_at updated_at
].freeze

namespace :ledger_entries do
  desc "Seed ledger entries with fake data. Usage: rake ledger_entries:seed[count] (default: 10_000)"
  task :seed, [ :count ] => :environment do |_t, args|
    require "faker"

    count        = (args[:count] || 10_000).to_i
    batch_size   = 5_000
    num_threads  = [ 4, (count.to_f / batch_size).ceil ].min.clamp(1, 4)
    statuses     = %w[pending processing completed failed reversed].freeze
    http_methods = %w[GET POST PUT PATCH DELETE].freeze

    # Pre-compute all time values once — avoids millions of ActiveSupport calls inside loops
    now        = Time.current
    thirty_ago = 30.days.ago
    ninety_ago = 90.days.ago
    now_iso    = now.iso8601
    now_pg     = now.strftime("%Y-%m-%d %H:%M:%S")

    puts "Pre-generating value pools..."
    pools = build_pools(ninety_ago, thirty_ago, now)

    puts "Seeding #{count} ledger entries in batches of #{batch_size} using #{num_threads} threads..."

    # Build the list of batch sizes upfront so Parallel can distribute them across threads
    batches  = [ batch_size ] * (count / batch_size) + (count % batch_size > 0 ? [ count % batch_size ] : [])
    mutex    = Mutex.new
    inserted = 0

    Parallel.each(batches, in_threads: num_threads) do |n|
      # Each thread checks out its own AR connection so raw PG COPY is isolated
      ActiveRecord::Base.connection_pool.with_connection do |ar_conn|
        rows = n.times.map { build_row(statuses, http_methods, pools, now_pg, now_iso) }
        copy_insert(ar_conn.raw_connection, rows)
        mutex.synchronize { inserted += n; print "\r  Inserted #{inserted}/#{count}" }
      end
    end

    puts "\nDone. #{inserted} ledger entries created."
  end

  # ---------------------------------------------------------------------------
  # Pool builder — generates Faker data once and samples from it per row,
  # cutting Faker call count from ~450M down to ~50K for 10M records.
  # ---------------------------------------------------------------------------
  def build_pools(ninety_ago, thirty_ago, now)
    {
      remarks:       1_000.times.map { Faker::Lorem.sentence(word_count: 8) }.freeze,
      domains:       500.times.map   { Faker::Internet.domain_name }.freeze,
      slugs:         500.times.map   { Faker::Internet.slug }.freeze,
      agents:        200.times.map   { Faker::Internet.user_agent }.freeze,
      bank_names:    100.times.map   { Faker::Bank.name }.freeze,
      products:      200.times.map   { Faker::Commerce.product_name }.freeze,
      messages:      500.times.map   { Faker::Lorem.sentence }.freeze,
      cities:        200.times.map   { Faker::Address.city }.freeze,
      countries:     50.times.map    { Faker::Address.country_code }.freeze,
      lats:          200.times.map   { Faker::Address.latitude }.freeze,
      lngs:          200.times.map   { Faker::Address.longitude }.freeze,
      currencies:    200.times.map   { Faker::Currency.code }.uniq.freeze,
      account_nums:  500.times.map   { Faker::Bank.account_number(digits: 10) }.freeze,
      routing_nums:  200.times.map   { Faker::Bank.routing_number }.freeze,
      ips:           500.times.map   { Faker::Internet.ip_v4_address }.freeze,
      success_times: 500.times.map   { Faker::Time.between(from: thirty_ago, to: now).strftime("%Y-%m-%d %H:%M:%S") }.freeze,
      last_trans:    500.times.map   { Faker::Time.between(from: ninety_ago, to: thirty_ago).iso8601 }.freeze,
    }
  end

  # ---------------------------------------------------------------------------
  # Row builder — returns a plain array matching LEDGER_COPY_COLUMNS order.
  # Remaining Faker calls (price) are kept for numeric variety.
  # ---------------------------------------------------------------------------
  def build_row(statuses, http_methods, pools, now_pg, now_iso)
    status    = statuses.sample
    amount    = Faker::Commerce.price(range: 1.0..50_000.0).to_s
    admin_fee = (amount.to_f * 0.015).round(2).to_s

    [
      SecureRandom.uuid,                                          # uuid
      amount,                                                     # amount
      rand(1..10_000).to_s,                                       # user_id
      status,                                                     # status
      pools[:remarks].sample,                                     # remarks
      admin_fee,                                                  # admin_fee
      "REF-#{SecureRandom.alphanumeric(12).upcase}",              # reference_number
      status == "completed" ? pools[:success_times].sample : nil, # success_at
      rand < 0.3 ? rand(1..500).to_s : nil,                       # promo_code_id
      build_payload(http_methods, pools, now_iso).to_json,        # payload
      build_metadata(amount, status, pools, now_iso).to_json,     # metadata
      now_pg,                                                     # created_at
      now_pg,                                                     # updated_at
    ]
  end

  # ---------------------------------------------------------------------------
  # PostgreSQL COPY — bypasses ActiveRecord overhead entirely.
  # For 10M rows this is ~3-5x faster than insert_all.
  # ---------------------------------------------------------------------------
  def copy_insert(raw_conn, rows)
    raw_conn.copy_data(
      "COPY ledger_entries (#{LEDGER_COPY_COLUMNS.join(', ')}) FROM STDIN WITH (FORMAT csv, NULL '')"
    ) do
      rows.each { |row| raw_conn.put_copy_data(CSV.generate_line(row)) }
    end
  end

  def build_payload(http_methods, pools, now_iso)
    method   = http_methods.sample
    endpoint = "/api/v#{rand(1..3)}/#{pools[:slugs].sample}"
    {
      request: {
        method:  method,
        url:     "https://#{pools[:domains].sample}#{endpoint}",
        path:    endpoint,
        query:   { page: rand(1..10), per_page: [ 20, 50, 100 ].sample },
        headers: {
          "Content-Type"  => "application/json",
          "Authorization" => "Bearer XX",
          "X-Request-Id"  => SecureRandom.uuid,
          "X-User-Agent"  => pools[:agents].sample,
          "Accept"        => "application/json"
        },
        body: method == "GET" ? nil : {
          amount:          Faker::Commerce.price(range: 1.0..10_000.0),
          currency:        pools[:currencies].sample,
          description:     pools[:products].sample,
          idempotency_key: SecureRandom.uuid,
          source: {
            account_number: pools[:account_nums].sample,
            routing_number: pools[:routing_nums].sample,
            bank_name:      pools[:bank_names].sample
          },
          destination: {
            account_number: pools[:account_nums].sample,
            routing_number: pools[:routing_nums].sample,
            bank_name:      pools[:bank_names].sample
          }
        }
      },
      response: {
        status:     [ 200, 201, 400, 422, 500 ].sample,
        headers:    {
          "Content-Type"    => "application/json",
          "X-Response-Time" => "#{rand(5..800)}ms",
          "X-Request-Id"    => SecureRandom.uuid
        },
        body:       {
          success:   true,
          message:   pools[:messages].sample,
          trace_id:  SecureRandom.hex(16),
          timestamp: now_iso
        },
        latency_ms: rand(5..800)
      }
    }
  end

  def build_metadata(amount, status, pools, now_iso)
    balance_before = rand(1_000..100_000).to_f
    balance_after  = (balance_before - amount.to_f).round(2)
    {
      before: {
        balance:           balance_before,
        status:            "active",
        transaction_count: rand(0..999),
        last_transaction:  pools[:last_trans].sample,
        risk_score:        rand(0..100),
        flags:             [],
        account: {
          tier:         [ "basic", "standard", "premium", "vip" ].sample,
          verified:     [ true, false ].sample,
          kyc_status:   [ "pending", "approved", "rejected" ].sample,
          credit_limit: rand(5_000..500_000).to_f,
          currency:     pools[:currencies].sample
        }
      },
      after: {
        balance:           balance_after,
        status:            status == "failed" ? "active" : status,
        transaction_count: rand(1..1_000),
        last_transaction:  now_iso,
        risk_score:        rand(0..100),
        flags:             status == "failed" ? [ "insufficient_funds" ] : [],
        account: {
          tier:         [ "basic", "standard", "premium", "vip" ].sample,
          verified:     true,
          kyc_status:   "approved",
          credit_limit: rand(5_000..500_000).to_f,
          currency:     pools[:currencies].sample
        }
      },
      audit: {
        triggered_by: [ "user", "system", "cron", "webhook" ].sample,
        ip_address:   pools[:ips].sample,
        device:       pools[:agents].sample,
        location: {
          country: pools[:countries].sample,
          city:    pools[:cities].sample,
          lat:     pools[:lats].sample,
          lng:     pools[:lngs].sample
        }
      }
    }
  end
end
