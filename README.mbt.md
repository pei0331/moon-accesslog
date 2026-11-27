# moon-accesslog

`moon-accesslog` is a dependency-free MoonBit analyzer for Nginx and Apache
Common/Combined access logs. It parses quoted request fields correctly and
turns a large log into a compact operational summary: requests, transferred
bytes, status and method counts, top paths, client addresses, and UTC-hour
traffic.

## Requirements

MoonBit compiler `moonc` 1.0.0-rc1 or newer, with the matching `moon` CLI.
Check your toolchain with:

```bash
moonc --version
moon --version
```

## Install

The module is published on [mooncakes.io](https://mooncakes.io/docs/pei0331/moon-accesslog):

```bash
moon add pei0331/moon-accesslog
```

Add the package to a `moon.pkg` file with the `@accesslog` alias:

```toml
import {
  "pei0331/moon-accesslog" @accesslog,
}
```
## Quick start

```bash
moon run cmd/main -- examples/access.log
moon run cmd/main -- --top 5 examples/access.log
moon run cmd/main -- --json examples/access.log
moon run cmd/main -- --csv examples/access.log
moon run cmd/main -- --method GET --path-prefix /api examples/access.log
moon run cmd/main -- --status-min 400 --status-max 599 --json examples/access.log
moon run cmd/main -- --max-error-rate 5 examples/access.log
moon run cmd/main -- --hour-prefix 23/Sep/2026:09 examples/access.log
moon run cmd/main -- --prometheus examples/access.log
moon run cmd/main -- --markdown --top 5 examples/access.log
moon run cmd/main -- --ndjson examples/access.log
```

`examples/multi-timezone.log` demonstrates the timezone and large-response
behaviour. It records the same instant from servers in `+0000`, `+0100` and
`+0800`, with two `1500000000`-byte responses and one `3000000000`-byte
response:

```bash
moon run cmd/main -- examples/multi-timezone.log
```

The report counts all three requests once in `23/Sep/2026:09:00` under
`Requests by hour (UTC)` and reports `Transferred bytes: 6000000000`, which
would be a negative total, or a rejected record, under 32-bit counters.

Malformed records are counted and skipped, while valid lines still contribute
to the report. The first release loads the selected file into memory before
analysis; it is intended for operational log files, not unbounded streams.

## Library API

```moonbit nocheck
let report = @accesslog.analyze(source)
println(report.to_text(top=10))
```

For a filtered library report:

```moonbit nocheck
///|
let options = @accesslog.AnalyzeOptions::new().with_hour_prefix(
  Some("23/Sep/2026:09"),
)

///|
let report = @accesslog.analyze_with_options(source, options)
```

`parse_line` accepts Common and Combined Log Format entries and returns a
structured record. `analyze` aggregates records without making network calls
or depending on a server runtime.

`Report::to_json()` emits deterministic JSON with totals and sorted count maps
for status codes, methods, paths, client addresses and UTC-hour buckets. The
CLI's `--json` flag selects the same machine-readable format for archival and
CI pipelines; `--top` remains available for the human-readable report.

`Report::to_csv()` and the CLI's `--csv` option emit a header plus normalized
`metric,key,value` rows. Values are escaped according to CSV rules, and the
same stable ordering is used on every run.

Reports also expose `error_requests()`, `error_rate_percent()` and
`unique_path_count()` for health checks and dashboards. Error requests include
both client and server failures (HTTP status 400 and above); the percentage is
rounded down to a whole number.
`Report::is_healthy(max_error_rate_percent)` provides the same inclusive budget
check for library callers. The CLI's `--max-error-rate N` exits with an error
when the analyzed report exceeds that budget, making it suitable for CI gates.

`AnalyzeOptions::with_hour_prefix(...)` and `--hour-prefix PREFIX` select a UTC
hour or day prefix using the native access-log timestamp format, which makes
repeatable time-window checks possible without locale or timezone dependencies.

Hour aggregation is timezone-safe. Each timestamp is parsed together with its
numeric offset and converted to UTC before it is bucketed, so `13:30:00 +0000`,
`14:30:00 +0100` and `21:30:00 +0800` all land in the same `13:00` bucket. Hour
prefixes are matched against the UTC-normalized timestamp for the same reason,
and buckets roll over correctly across day, month and year boundaries. Reports
label this dimension `Requests by hour (UTC)` and `utc_hour`. Timestamps that
cannot be parsed keep their raw local hour so their records are still counted.

The text report lists every UTC hour bucket in chronological order rather than a
top-N slice, so logs spanning more than 24 hours cannot hide traffic behind the
row limit. JSON and CSV output already emitted every bucket.

Byte counters are 64-bit. `AccessRecord.bytes`, `Report.total_bytes`,
`Report.route_bytes_counts`, `Report::average_bytes`, `Report::largest_routes`
and `EndpointSummary.total_bytes`/`average_bytes` are `Int64`, so a single
multi-gigabyte response is accepted instead of rejected, and totals far above
`2^31 - 1` bytes stay correct. Library callers should compare or assign with
`L`-suffixed literals such as `3_000_000_000L`.

Filtering is available without changing the source data. The CLI accepts
`--method`, `--path-prefix`, `--address`, `--status-min` and `--status-max`;
filtered valid records are reported separately as `filtered_lines`. The library
equivalent is `AnalyzeOptions::from(...)` plus `analyze_with_options(...)`.

Every record exposes both its original request target (`path`) and the route
with the query string removed (`route`). Reports include route counts, HTTP
status-class counts, success/client-error/server-error metrics, and structured
`top_paths`, `top_routes` and `top_addresses` results. `Analyzer::push` and
`analyze_lines` support incremental or pre-split input for callers that do not
want to assemble one large source string.

Reports also aggregate User-Agent, referrer, protocol and query parameter names.
Operational APIs include `slo_snapshot()`, `findings()`, `endpoint_summaries()`,
`top_error_routes()`, `largest_routes()` and `within_budgets(...)`. Exporters
cover Prometheus text exposition (`to_prometheus`), Markdown (`to_markdown`),
line-oriented NDJSON (`to_ndjson`), environment key/value snapshots (`to_env`)
and compact health JSON (`to_summary_json`).

## Development

```bash
moon fmt --check
moon info
moon check
moon test
moon run cmd/main -- examples/access.log
moon run cmd/main -- --json examples/access.log
moon run cmd/main -- --status-min 400 examples/access.log
moon run cmd/main -- --prometheus examples/access.log
moon build --target native
```

The test suite covers malformed records, quoted fields, query/route handling,
filter accounting, deterministic output ordering, incremental analysis and
status health metrics, time-prefix filtering, malformed-field rejection and
operational exporter output, plus regression coverage for UTC hour normalization
across offsets and day boundaries and for byte totals above the 32-bit signed
range.

## License

Apache-2.0. See [LICENSE](LICENSE).
