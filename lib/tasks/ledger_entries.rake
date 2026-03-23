namespace :ledger_entries do
  desc "Seed ledger entries with fake data. Usage: rake ledger_entries:seed[count] (default: 10_000)"
  task :seed, [ :count ] => :environment do |_t, args|
    require "faker"

    count      = (args[:count] || 10_000).to_i
    batch_size = 500
    statuses   = %w[pending processing completed failed reversed].freeze
    http_methods = %w[GET POST PUT PATCH DELETE].freeze

    now = Time.current

    puts "Seeding #{count} ledger entries in batches of #{batch_size}..."

    inserted = 0

    count.times.each_slice(batch_size) do |slice|
      rows = slice.map do
        user_id    = Faker::Number.between(from: 1, to: 10_000)
        status     = statuses.sample
        amount     = Faker::Commerce.price(range: 1.0..50_000.0).to_s
        admin_fee  = (amount.to_f * 0.015).round(2).to_s
        success_at = status == "completed" ? Faker::Time.between(from: 30.days.ago, to: now) : nil

        {
          uuid:             SecureRandom.uuid,
          amount:           amount,
          user_id:          user_id,
          status:           status,
          remarks:          Faker::Lorem.sentence(word_count: 8),
          admin_fee:        admin_fee,
          reference_number: "REF-#{Faker::Alphanumeric.alphanumeric(number: 12).upcase}",
          success_at:       success_at,
          promo_code_id:    rand < 0.3 ? Faker::Number.between(from: 1, to: 500) : nil,
          payload:          build_payload(http_methods),
          metadata:         build_metadata(amount, status),
          created_at:       now,
          updated_at:       now
        }
      end

      LedgerEntry.insert_all(rows)
      inserted += rows.size
      print "\r  Inserted #{inserted}/#{count}"
    end

    puts "\nDone. #{inserted} ledger entries created."
  end

  def build_payload(http_methods)
    method   = http_methods.sample
    endpoint = "/api/v#{rand(1..3)}/#{Faker::Internet.slug}"
    {
      request: {
        method:     method,
        url:        "https://#{Faker::Internet.domain_name}#{endpoint}",
        path:       endpoint,
        query:      { page: rand(1..10), per_page: [ 20, 50, 100 ].sample },
        headers:    {
          "Content-Type"  => "application/json",
          "Authorization" => "Bearer XX",
          "X-Request-Id"  => SecureRandom.uuid,
          "X-User-Agent"  => Faker::Internet.user_agent,
          "Accept"        => "application/json"
        },
        body:       method == "GET" ? nil : {
          amount:           Faker::Commerce.price(range: 1.0..10_000.0),
          currency:         Faker::Currency.code,
          description:      Faker::Commerce.product_name,
          idempotency_key:  SecureRandom.uuid,
          source: {
            account_number: Faker::Bank.account_number(digits: 10),
            routing_number: Faker::Bank.routing_number,
            bank_name:      Faker::Bank.name
          },
          destination: {
            account_number: Faker::Bank.account_number(digits: 10),
            routing_number: Faker::Bank.routing_number,
            bank_name:      Faker::Bank.name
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
          success:    true,
          message:    Faker::Lorem.sentence,
          trace_id:   SecureRandom.hex(16),
          timestamp:  Time.current.iso8601
        },
        latency_ms: rand(5..800)
      }
    }.as_json
  end

  def build_metadata(amount, status)
    balance_before = Faker::Number.between(from: 1_000, to: 100_000).to_f
    balance_after  = (balance_before - amount.to_f).round(2)
    {
      before: {
        balance:          balance_before,
        status:           "active",
        transaction_count: Faker::Number.between(from: 0, to: 999),
        last_transaction:  Faker::Time.between(from: 90.days.ago, to: 30.days.ago).iso8601,
        risk_score:        Faker::Number.between(from: 0, to: 100),
        flags:             [],
        account: {
          tier:          [ "basic", "standard", "premium", "vip" ].sample,
          verified:      [ true, false ].sample,
          kyc_status:    [ "pending", "approved", "rejected" ].sample,
          credit_limit:  Faker::Number.between(from: 5_000, to: 500_000).to_f,
          currency:      Faker::Currency.code
        }
      },
      after: {
        balance:          balance_after,
        status:           status == "failed" ? "active" : status,
        transaction_count: Faker::Number.between(from: 1, to: 1_000),
        last_transaction:  Time.current.iso8601,
        risk_score:        Faker::Number.between(from: 0, to: 100),
        flags:             status == "failed" ? [ "insufficient_funds" ] : [],
        account: {
          tier:          [ "basic", "standard", "premium", "vip" ].sample,
          verified:      true,
          kyc_status:    "approved",
          credit_limit:  Faker::Number.between(from: 5_000, to: 500_000).to_f,
          currency:      Faker::Currency.code
        }
      },
      audit: {
        triggered_by: [ "user", "system", "cron", "webhook" ].sample,
        ip_address:   Faker::Internet.ip_v4_address,
        device:       Faker::Internet.user_agent,
        location: {
          country: Faker::Address.country_code,
          city:    Faker::Address.city,
          lat:     Faker::Address.latitude,
          lng:     Faker::Address.longitude
        }
      }
    }.as_json
  end
end
