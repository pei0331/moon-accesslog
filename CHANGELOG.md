# Changelog

## 0.4.5 - 2026-11-27

### Changed

- Document the minimum `moonc` version (`1.0.0-rc1`) in the module README so
  the acceptance toolchain requirement is explicit and reproducible.

## 0.4.4 - 2026-11-27

### Fixed

- The text report rendered `Requests by hour (UTC)` through the top-N renderer,
  which ordered buckets by request count and stopped after 24 rows. Logs spanning
  more than 24 hours therefore dropped whole hours from the visible report, the
  same undercounting class as the timezone finding. Hour buckets are now always
  listed, in chronological order derived from epoch seconds rather than a lexical
  compare that would interleave days across months and years.

## 0.4.3 - 2026-11-27

### Added

- `examples/multi-timezone.log`, a runnable example whose expected output is one
  shared UTC hour bucket for three different offsets and a
  `Transferred bytes: 6000000000` total, documented in the README.

### CI

- Restored the `moon fmt --check` step, added a generated-interface drift check
  for `pkg.generated.mbti`, and asserted the multi-timezone byte-accounting
  totals on every push and pull request.

## 0.4.2 - 2026-11-27

### Fixed

- Hour aggregation is now normalized to UTC. Timestamps are parsed with their
  numeric offset (`+0800`, `-0500`, `+0545`) and converted to UTC before the
  hour bucket is derived, so records describing the same instant from servers in
  different time zones are counted together instead of being split across
  adjacent hour buckets and undercounted. The text report section is now
  `Requests by hour (UTC)` and the CSV metric key is `utc_hour`.
- Byte accounting no longer overflows or rejects valid records. Response sizes
  are parsed and accumulated as `Int64`, so a single record above
  `2^31 - 1` bytes (for example `3000000000`) is accepted instead of being
  dropped as invalid, and two `1500000000`-byte records now total `3000000000`
  instead of a negative number.
- `AnalyzeOptions::with_hour_prefix(...)` and CLI `--hour-prefix` now match
  against the UTC-normalized timestamp instead of the raw offset-bearing text.
- `Report::merge` sums 64-bit route byte counters, so parallel aggregation of
  large logs keeps byte totals correct.

### Changed

- Public byte-typed values moved from `Int` to `Int64`:
  `AccessRecord.bytes`, `Report.total_bytes`, `Report.route_bytes_counts`,
  `Report::average_bytes`, `Report::largest_routes` and
  `EndpointSummary.total_bytes`/`average_bytes`. Callers comparing against
  integer literals need `L`-suffixed literals.
- Records whose timestamp cannot be parsed still contribute to reports, using
  their raw local hour as a fallback bucket rather than being discarded.

### Tests

- Regression coverage for the two acceptance findings: one same-instant log that
  mixes `+0000`, `+0100`, `+0800`, `-0530` and `+0545` offsets must produce a
  single UTC hour bucket, and byte fields of `1500000000`/`3000000000` bytes must
  both parse and total correctly instead of turning negative.
- Coverage for day-boundary rollover, UTC hour-prefix filtering, the
  unparseable-timestamp fallback bucket, and `Report::merge` on 64-bit byte
  totals.

## 0.4.1 - 2026-10-25

### Changed

- Publish the module on mooncakes.io as `pei0331/moon-accesslog` and
  document registry installation.

## 0.4.0 - 2026-10-25

### Added

- Add User-Agent, referrer, protocol and query-key dimensions.
- Add SLO snapshots, route budgets, findings, endpoint summaries and route size
  rankings for operational dashboards.
- Add Prometheus, Markdown, NDJSON, environment and compact JSON exporters.
- Add CLI `--prometheus`, `--markdown` and `--ndjson` output modes.
- Add strict delimiter validation and whitespace-tolerant request parsing.
- Add `Report::merge`, `Report::is_healthy` and CLI `--max-error-rate` for
  parallel aggregation and CI quality gates.
- Add UTC hour-prefix filtering and reject invalid protocol, status and byte
  fields before aggregation.
- Add composable method, route-prefix, address and status-range filters through
  `AnalyzeOptions`, `analyze_with_options` and matching CLI flags.
- Add the functional incremental `Analyzer` API and `analyze_lines` helper for
  chunked or pre-split input.
- Add query-string aware `route` fields, route aggregation, status classes,
  success/client/server error metrics and structured Top-N APIs.
- Add CSV report output through `Report::to_csv()` and the CLI `--csv` flag.
- Add error request, whole-number error rate and unique-path metrics to reports.
- Add deterministic JSON report output through `Report::to_json()`.
- Add the CLI `--json` flag for archive and CI workflows.
- Add regression coverage for JSON totals and sorted path counts.

## 0.1.0

- Initial Common and Combined Log Format parser and analyzer.
