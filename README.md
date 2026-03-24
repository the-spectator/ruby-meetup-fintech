# Ruby Meetup — Fintech Memory Demo

A Rails 8.1 app demonstrating memory consumption during large CSV export and import, visualised live in Grafana. Built for a meetup talk on Ruby memory optimisation.

---

## Stack

| Component | Technology |
|---|---|
| App | Rails 8.1.2, Ruby 3.4.4 |
| Database | PostgreSQL 16 |
| Queue | Sidekiq 8 + Redis 7 |
| Metrics | Prometheus (scrapes Sidekiq on :9394) |
| Dashboard | Grafana 10.4 |

---

## Quick Start

```bash
# 1. Set master key
echo "RAILS_MASTER_KEY=$(cat config/master.key)" > .env

# 2. Build and start all services
docker compose up --build

# 3. Prepare DB and seed 10,000 ledger entries
docker compose exec web bin/rails db:prepare
docker compose exec web bash -c "bin/rake 'ledger_entries:seed[10000]'"
```

Open Grafana at **http://localhost:3001** (no login required).

---

## Services

| Service | URL |
|---|---|
| Rails app | http://localhost:3000 |
| Grafana | http://localhost:3001 |
| Prometheus | http://localhost:9090 |
| Sidekiq metrics | http://localhost:9394/metrics |
| PostgreSQL | localhost:5433 |

---

## Demo: CSV Export

Two jobs — naive vs streaming — showing how in-memory CSV building spikes RSS.

```bash
# Unoptimized — builds full CSV string in heap
docker compose exec web bin/rails runner "LedgerExportJob.perform_later"

# Optimized — streams to Tempfile via CSV.generate + Tempfile
docker compose exec web bin/rails runner "OptimizedLedgerExportJob.perform_later"
```

Dashboard: **Ledger Export Memory Demo**

---

## Demo: CSV Import

Three approaches showing how CSV reading strategy affects memory.

```bash
# Get the exported document ID
docker compose exec web bin/rails runner "puts ExportedDocument.last.id"

# Unoptimized — file.download into String, then CSV.parse (full file in heap)
docker compose exec web bin/rails runner "LedgerImportJob.perform_later(<id>)"

# Optimized — file.open + CSV.open.lazy.each_slice (one slice in heap)
docker compose exec web bin/rails runner "OptimizedLedgerImportJob.perform_later(<id>)"
```

Dashboard: **Ledger Import Memory Demo** — overlays Export RSS (red) vs Import RSS (blue).

---

## Benchmark Tasks

Run locally against the Docker DB for quick before/after memory readings.

```bash
# CSV write benchmark
bin/rake 'benchmark:csv_write[unoptimized]'
bin/rake 'benchmark:csv_write[optimized]'

# CSV read benchmark (three modes)
bin/rake 'benchmark:csv_read[unoptimized]'
bin/rake 'benchmark:csv_read[optimized]'
bin/rake 'benchmark:csv_read[most_optimized]'   # CSV.new(file) directly on IO

# Full memory profiler report (saved to log/memory_profiler_report.txt)
bin/rake 'benchmark:memory_profiler[unoptimized]'
bin/rake 'benchmark:memory_profiler[optimized]'
```

Output format:
```
Start memory usage: 98.4MB
End memory usage: 312.7MB
Time taken: 0m 08s 423ms
```

---

## Resource Constraints

The Sidekiq container is intentionally capped to demonstrate OOM behaviour:

```yaml
mem_limit: 500m
cpus: "1.0"
```

If the unoptimized export exceeds 500MB, Docker OOM-kills the container — that's the point.

---

## Seeder

```bash
# Default 10,000 rows
docker compose exec web bash -c "bin/rake 'ledger_entries:seed[10000]'"

# Custom count
docker compose exec web bash -c "bin/rake 'ledger_entries:seed[100000]'"
```

Uses PostgreSQL `COPY` with parallel threads for fast bulk insertion.
