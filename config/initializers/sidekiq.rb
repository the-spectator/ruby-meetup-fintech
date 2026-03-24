require "prometheus/client"
require "prometheus/client/formats/text"

PROM_REGISTRY = Prometheus::Client.registry

SIDEKIQ_RSS_GAUGE = PROM_REGISTRY.gauge(
  :sidekiq_process_rss_bytes,
  docstring: "RSS memory of the Sidekiq worker process in bytes"
)

EXPORT_ROWS_COUNTER = PROM_REGISTRY.counter(
  :ledger_export_rows_total,
  docstring: "Total number of ledger entry rows processed by the export job"
)

IMPORT_RSS_GAUGE = PROM_REGISTRY.gauge(
  :sidekiq_import_rss_bytes,
  docstring: "RSS memory of the Sidekiq worker process during import"
)

IMPORT_ROWS_COUNTER = PROM_REGISTRY.counter(
  :ledger_import_rows_total,
  docstring: "Total number of ledger entry rows touched by the import job"
)

redis_url = ENV.fetch("REDIS_URL", "redis://localhost:6379/0")

Sidekiq.configure_server do |config|
  config.redis = { url: redis_url }

  config.on(:startup) do
    Thread.new do
      require "webrick"
      server = WEBrick::HTTPServer.new(
        Port: 9394,
        Logger: WEBrick::Log.new("/dev/null"),
        AccessLog: []
      )
      server.mount_proc "/metrics" do |_req, res|
        res.status = 200
        res["Content-Type"] = Prometheus::Client::Formats::Text::CONTENT_TYPE
        res.body = Prometheus::Client::Formats::Text.marshal(PROM_REGISTRY)
      end
      server.start
    end
  end
end

Sidekiq.configure_client do |config|
  config.redis = { url: redis_url }
end
