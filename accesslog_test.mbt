///|
test "parse combined log with quoted request and user agent" {
  let record = @moon-accesslog.parse_line(
    "127.0.0.1 - alice [10/Oct/2000:13:55:36 +0000] \"GET /index.html HTTP/1.1\" 200 2326 \"https://example.test/\" \"Mozilla/5.0 (X11; Linux x86_64)\"",
  )
  assert_true(record is Some(_))
  match record {
    Some(value) => {
      assert_eq(value.http_method, "GET")
      assert_eq(value.path, "/index.html")
      assert_eq(value.status, 200)
      assert_eq(value.bytes, 2326)
      assert_eq(value.user_agent, "Mozilla/5.0 (X11; Linux x86_64)")
    }
    None => abort("expected record")
  }
}

///|
test "reject malformed access log lines" {
  assert_true(@moon-accesslog.parse_line("not a log") is None)
  assert_true(
    @moon-accesslog.parse_line("127.0.0.1 - - [bad] \"GET / HTTP/1.1\" nope 10")
    is None,
  )
}

///|
test "aggregate status method paths bytes and hours" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 100\n127.0.0.2 - - [10/Oct/2000:13:56:36 +0000] \"GET /a HTTP/1.1\" 200 50\n127.0.0.1 - - [10/Oct/2000:14:01:00 +0000] \"POST /b HTTP/1.1\" 404 7\nbad line"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 3)
  assert_eq(report.invalid_lines, 1)
  assert_eq(report.total_bytes, 157)
  assert_eq(report.error_requests(), 1)
  assert_eq(report.error_rate_percent(), 33)
  assert_eq(report.unique_path_count(), 2)
  assert_eq(report.path_counts.get("/a"), Some(2))
  assert_eq(report.status_counts.get(404), Some(1))
  assert_eq(report.hourly_counts.get("10/Oct/2000:13:00"), Some(2))
  assert_true(report.to_text(top=1).contains("Transferred bytes: 157"))
}

///|
test "same instant in different offsets shares one UTC hour bucket" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:30:00 +0000] \"GET /a HTTP/1.1\" 200 1\n127.0.0.2 - - [10/Oct/2000:14:30:00 +0100] \"GET /b HTTP/1.1\" 200 2\n127.0.0.3 - - [10/Oct/2000:21:30:00 +0800] \"GET /c HTTP/1.1\" 200 3"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 3)
  assert_eq(report.hourly_counts.get("10/Oct/2000:13:00"), Some(3))
  assert_true(report.hourly_counts.get("10/Oct/2000:14:00") is None)
  assert_true(report.hourly_counts.get("10/Oct/2000:22:00") is None)
  let options = @moon-accesslog.AnalyzeOptions::new().with_hour_prefix(
    Some("10/Oct/2000:13"),
  )
  assert_eq(@moon-accesslog.analyze_with_options(source, options).requests, 3)
}

///|
test "UTC buckets roll over across day boundaries" {
  let source = "127.0.0.1 - - [10/Oct/2000:23:30:00 +0000] \"GET /a HTTP/1.1\" 200 1\n127.0.0.2 - - [11/Oct/2000:00:30:00 +0100] \"GET /b HTTP/1.1\" 200 2"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.hourly_counts.get("10/Oct/2000:23:00"), Some(2))
  assert_true(report.hourly_counts.get("11/Oct/2000:00:00") is None)
}

///|

///|
test "text report lists every hour bucket in chronological order" {
  let parts : Array[String] = []
  let mut expected = ""
  let mut hour = 0
  while hour < 24 {
    let label = if hour < 10 {
      "0" + hour.to_string()
    } else {
      hour.to_string()
    }
    parts.push(
      "10.0.0.1 - - [30/Sep/2026:\{label}:00:00 +0000] \"GET /a HTTP/1.1\" 200 1",
    )
    expected = expected + "  30/Sep/2026:\{label}:00: 1\n"
    hour += 1
  }
  // Two more buckets on the next day, so the log spans more than the 24 rows
  // the top-N renderers are limited to.
  for label in ["00", "01"] {
    parts.push(
      "10.0.0.2 - - [01/Oct/2026:\{label}:00:00 +0000] \"GET /a HTTP/1.1\" 200 1",
    )
    expected = expected + "  01/Oct/2026:\{label}:00: 1\n"
  }
  let report = @moon-accesslog.analyze(parts.join("\n"))
  assert_eq(report.requests, 26)
  assert_eq(report.hourly_counts.length(), 26)
  let text = report.to_text()
  assert_true(text.contains("Requests by hour (UTC)\n" + expected))
  assert_true(text.has_suffix(expected))
} ///|

///|
test "negative and half-hour offsets normalize into one UTC bucket" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:30:00 +0000] \"GET /a HTTP/1.1\" 200 1\n127.0.0.2 - - [10/Oct/2000:08:00:00 -0530] \"GET /b HTTP/1.1\" 200 2\n127.0.0.3 - - [10/Oct/2000:19:15:00 +0545] \"GET /c HTTP/1.1\" 200 3"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 3)
  assert_eq(report.hourly_counts.get("10/Oct/2000:13:00"), Some(3))
  assert_true(report.hourly_counts.get("10/Oct/2000:08:00") is None)
  assert_true(report.hourly_counts.get("10/Oct/2000:19:00") is None)
}

///|
test "unparseable timestamps still count and keep a fallback hour" {
  let source = "127.0.0.1 - - [32/Foo/1800:07:08:09 +0000] \"GET /a HTTP/1.1\" 200 4000000000"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 1)
  assert_eq(report.invalid_lines, 0)
  assert_eq(report.total_bytes, 4_000_000_000L)
  assert_eq(report.hourly_counts.get("32/Foo/1800:07:00"), Some(1))
}

///|
test "byte counters use 64-bit arithmetic without rejecting large records" {
  let big = @moon-accesslog.parse_line(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /big HTTP/1.1\" 200 3000000000",
  )
  match big {
    Some(record) => assert_eq(record.bytes, 3_000_000_000L)
    None => abort("expected 3 GB record to parse")
  }
  let source = "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /big HTTP/1.1\" 200 1500000000\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /big HTTP/1.1\" 200 1500000000\n127.0.0.2 - - [10/Oct/2000:13:57:36 +0000] \"GET /other HTTP/1.1\" 200 3000000000"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 3)
  assert_eq(report.invalid_lines, 0)
  assert_eq(report.total_bytes, 6_000_000_000L)
  assert_eq(report.route_bytes_counts.get("/big"), Some(3_000_000_000L))
  assert_eq(report.largest_routes(1)[0], ("/big", 3_000_000_000L))
  assert_true(report.to_csv().contains("route_bytes,/big,3000000000\n"))
  let summaries = report.endpoint_summaries(2)
  assert_eq(summaries[0].total_bytes, 3_000_000_000L)
  assert_eq(summaries[0].average_bytes, 1_500_000_000L)
  assert_eq(report.average_bytes(), 2_000_000_000L)
}

///|
test "byte totals remain positive beyond 32-bit signed range" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 3000000000\n127.0.0.2 - - [10/Oct/2000:13:56:36 +0000] \"GET /a HTTP/1.1\" 200 3000000000"
  let report = @moon-accesslog.analyze(source)
  assert_eq(report.requests, 2)
  assert_eq(report.invalid_lines, 0)
  assert_eq(report.total_bytes, 6_000_000_000L)
  assert_eq(report.route_bytes_counts.get("/a"), Some(6_000_000_000L))
  assert_eq(report.average_bytes(), 3_000_000_000L)
  let merged = report.merge(@moon-accesslog.analyze(source))
  assert_eq(merged.total_bytes, 12_000_000_000L)
  assert_eq(merged.route_bytes_counts.get("/a"), Some(12_000_000_000L))
}

///|
test "common format defaults optional fields" {
  let record = @moon-accesslog.parse_line(
    "192.0.2.1 - - [10/Oct/2000:13:55:36 +0000] \"HEAD /health HTTP/1.0\" 204 -",
  )
  match record {
    Some(value) => {
      assert_eq(value.bytes, 0)
      assert_eq(value.referrer, "-")
      assert_eq(value.user_agent, "-")
    }
    None => abort("expected record")
  }
}

///|
test "render deterministic JSON with escaped keys" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /quote-path HTTP/1.1\" 200 3",
  )
  let json = report.to_json()
  assert_true(json.contains("\"requests\":1"))
  assert_true(json.contains("\"total_bytes\":3"))
  assert_true(json.contains("\"error_requests\":0"))
  assert_true(json.contains("\"unique_paths\":1"))
  assert_true(json.contains("\"/quote-path\":1"))
}

///|
test "render CSV metrics with a header" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 3",
  )
  let csv = report.to_csv()
  assert_true(csv.has_prefix("metric,key,value\n"))
  assert_true(csv.contains("summary,total_bytes,3\n"))
  assert_true(csv.contains("path,/a,1\n"))
}

///|
test "split request query from route and count both dimensions" {
  let record = @moon-accesslog.parse_line(
    "192.0.2.9 - - [10/Oct/2000:13:55:36 +0000] \"GET /search?q=moon&sort=new HTTP/1.1\" 200 12",
  )
  match record {
    Some(value) => {
      assert_eq(value.path, "/search?q=moon&sort=new")
      assert_eq(value.route, "/search")
      assert_eq(value.query, "q=moon&sort=new")
    }
    None => abort("expected record")
  }
  let report = @moon-accesslog.analyze(
    "192.0.2.9 - - [10/Oct/2000:13:55:36 +0000] \"GET /search?q=moon HTTP/1.1\" 200 12\n192.0.2.9 - - [10/Oct/2000:13:56:36 +0000] \"GET /search?q=bit HTTP/1.1\" 200 8",
  )
  assert_eq(report.path_counts.get("/search?q=moon"), Some(1))
  assert_eq(report.route_counts.get("/search"), Some(2))
}

///|
test "filter options count excluded valid records separately" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /api/a HTTP/1.1\" 200 10\n127.0.0.2 - - [10/Oct/2000:13:56:36 +0000] \"POST /api/b HTTP/1.1\" 201 20\n127.0.0.1 - - [10/Oct/2000:13:57:36 +0000] \"GET /health HTTP/1.1\" 503 4\nbad line"
  let options = @moon-accesslog.AnalyzeOptions::from(
    Some("GET"),
    Some("/api"),
    Some("127.0.0.1"),
    Some(200),
    Some(299),
  )
  let report = @moon-accesslog.analyze_with_options(source, options)
  assert_eq(report.total_lines, 4)
  assert_eq(report.invalid_lines, 1)
  assert_eq(report.filtered_lines, 2)
  assert_eq(report.requests, 1)
  assert_eq(report.total_bytes, 10)
}

///|
test "incremental analyzer matches batch analysis" {
  let lines : Array[String] = [
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 10", "127.0.0.2 - - [10/Oct/2000:14:01:36 +0000] \"POST /b HTTP/1.1\" 500 20",
    "not valid",
  ]
  let options = @moon-accesslog.AnalyzeOptions::new()
  let incremental = @moon-accesslog.Analyzer::new(options)
    .push(lines[0])
    .push(lines[1])
    .push(lines[2])
    .finish()
  let batch = @moon-accesslog.analyze_lines(
    lines,
    @moon-accesslog.AnalyzeOptions::new(),
  )
  assert_eq(incremental.requests, batch.requests)
  assert_eq(incremental.invalid_lines, batch.invalid_lines)
  assert_eq(incremental.total_bytes, batch.total_bytes)
  assert_eq(incremental.status_counts.get(500), Some(1))
}

///|
test "status metrics and top results are deterministic" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /z HTTP/1.1\" 200 1\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /a HTTP/1.1\" 404 2\n127.0.0.2 - - [10/Oct/2000:13:57:36 +0000] \"GET /a HTTP/1.1\" 503 3\n127.0.0.2 - - [10/Oct/2000:13:58:36 +0000] \"GET /z HTTP/1.1\" 301 4",
  )
  assert_eq(report.success_requests(), 2)
  assert_eq(report.client_error_requests(), 1)
  assert_eq(report.server_error_requests(), 1)
  assert_eq(report.success_rate_percent(), 50)
  assert_eq(report.status_class_counts().get("5xx"), Some(1))
  let top = report.top_paths(2)
  assert_eq(top[0], ("/a", 2))
  assert_eq(top[1], ("/z", 2))
  let routes = report.top_routes(1)
  assert_eq(routes[0], ("/a", 2))
}

///|
test "machine outputs include filtering and health metrics" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 3",
  )
  assert_true(report.to_json().contains("\"filtered_lines\":0"))
  assert_true(report.to_json().contains("\"success_rate_percent\":100"))
  assert_true(report.to_json().contains("\"success_requests\":1"))
  assert_true(report.to_json().contains("\"route_counts\""))
  assert_true(report.to_json().contains("\"status_class_counts\":{\"2xx\":1}"))
  assert_true(report.to_csv().contains("summary,success_rate_percent,100\n"))
  assert_true(report.to_csv().contains("status_class,2xx,1\n"))
  assert_true(report.to_text().contains("Top routes (query excluded)"))
}

///|
test "parser accepts repeated request whitespace" {
  let record = @moon-accesslog.parse_line(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET   /spaced   HTTP/1.1\" 200 1",
  )
  match record {
    Some(value) => {
      assert_eq(value.http_method, "GET")
      assert_eq(value.path, "/spaced")
      assert_eq(value.protocol, "HTTP/1.1")
    }
    None => abort("expected repeated whitespace to parse")
  }
}

///|
test "parser rejects unterminated fields" {
  assert_true(
    @moon-accesslog.parse_line(
      "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /broken HTTP/1.1 200 1",
    )
    is None,
  )
  assert_true(
    @moon-accesslog.parse_line(
      "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000 \"GET /broken HTTP/1.1\" 200 1",
    )
    is None,
  )
}

///|
test "reports merge without losing counters" {
  let first = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 10\nbad",
  )
  let second = @moon-accesslog.analyze(
    "127.0.0.2 - - [10/Oct/2000:14:01:36 +0000] \"POST /b HTTP/1.1\" 500 20",
  )
  let merged = first.merge(second)
  assert_eq(merged.total_lines, 3)
  assert_eq(merged.invalid_lines, 1)
  assert_eq(merged.requests, 2)
  assert_eq(merged.total_bytes, 30)
  assert_eq(merged.status_counts.get(200), Some(1))
  assert_eq(merged.status_counts.get(500), Some(1))
}

///|
test "health budget uses inclusive error percentage" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 1\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /b HTTP/1.1\" 500 1",
  )
  assert_true(report.is_healthy(50))
  assert_true(!report.is_healthy(49))
}

///|
test "hour prefix filter keeps matching UTC buckets" {
  let source = "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 1\n127.0.0.1 - - [10/Oct/2000:14:01:36 +0000] \"GET /b HTTP/1.1\" 200 2"
  let options = @moon-accesslog.AnalyzeOptions::new().with_hour_prefix(
    Some("10/Oct/2000:13"),
  )
  let report = @moon-accesslog.analyze_with_options(source, options)
  assert_eq(report.requests, 1)
  assert_eq(report.filtered_lines, 1)
  assert_eq(report.path_counts.get("/a"), Some(1))
}

///|
test "reject invalid status bytes and protocol" {
  assert_true(
    @moon-accesslog.parse_line(
      "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a FTP/1.0\" 200 1",
    )
    is None,
  )
  assert_true(
    @moon-accesslog.parse_line(
      "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 99 1",
    )
    is None,
  )
  assert_true(
    @moon-accesslog.parse_line(
      "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 -1",
    )
    is None,
  )
}

///|
test "collect observability dimensions" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /search?q=moon&sort=new HTTP/1.1\" 200 10 \"https://example.test\" \"Mozilla/5.0\"\n127.0.0.2 - - [10/Oct/2000:13:56:36 +0000] \"POST /search?q=bit HTTP/2\" 500 20 \"-\" \"curl/8\"",
  )
  assert_eq(report.query_requests, 2)
  assert_eq(report.query_request_percent(), 100)
  assert_eq(report.query_key_counts.get("q"), Some(2))
  assert_eq(report.query_key_counts.get("sort"), Some(1))
  assert_eq(report.user_agent_counts.get("Mozilla/5.0"), Some(1))
  assert_eq(report.protocol_counts.get("HTTP/2"), Some(1))
  assert_eq(report.average_bytes(), 15)
}

///|
test "endpoint summaries retain route bytes and errors" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /api/items HTTP/1.1\" 200 10\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /api/items HTTP/1.1\" 500 30\n127.0.0.1 - - [10/Oct/2000:13:57:36 +0000] \"GET /health HTTP/1.1\" 200 5",
  )
  let summaries = report.endpoint_summaries(2)
  assert_eq(summaries[0].route, "/api/items")
  assert_eq(summaries[0].requests, 2)
  assert_eq(summaries[0].errors, 1)
  assert_eq(summaries[0].total_bytes, 40)
  assert_eq(summaries[0].error_rate_percent, 50)
  assert_eq(summaries[0].depth, 2)
}

///|
test "findings identify server errors and malformed input" {
  let report = @moon-accesslog.analyze(
    "bad line\n127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 500 1",
  )
  let findings = report.findings()
  assert_true(findings.length() >= 2)
  assert_eq(findings[0].code, "HIGH_ERROR_RATE")
  assert_true(
    report.to_prometheus("web.api").contains("web_api_requests_total 1"),
  )
  assert_true(report.to_markdown().contains("# Access log report"))
  assert_true(report.to_ndjson().contains("\"type\":\"status\""))
}

///|
test "request class and route depth metrics are stable" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET / HTTP/1.1\" 200 1\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /a/b HTTP/1.1\" 302 1\n127.0.0.1 - - [10/Oct/2000:13:57:36 +0000] \"GET /a/b HTTP/1.1\" 404 1",
  )
  assert_eq(report.request_class_counts().get("success"), Some(1))
  assert_eq(report.request_class_counts().get("redirect"), Some(1))
  assert_eq(report.request_class_counts().get("client_error"), Some(1))
  assert_eq(report.route_depth_counts().get(0), Some(1))
  assert_eq(report.route_depth_counts().get(2), Some(2))
  assert_eq(report.status_class_percent("4xx"), 33)
}

///|
test "service objectives and route budgets are deterministic" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 10\n127.0.0.1 - - [10/Oct/2000:13:56:36 +0000] \"GET /a HTTP/1.1\" 500 20\n127.0.0.1 - - [10/Oct/2000:13:57:36 +0000] \"GET /b HTTP/1.1\" 404 30",
  )
  let snapshot = report.slo_snapshot()
  assert_eq(snapshot.total_requests, 3)
  assert_eq(snapshot.server_errors, 1)
  assert_eq(snapshot.availability_percent, 33)
  assert_true(!report.within_budgets(30, 0))
  assert_eq(report.unhealthy_route_count(20), 2)
  assert_eq(report.top_error_routes(1)[0], ("/a", 1))
  assert_eq(report.largest_routes(1)[0], ("/a", 30))
}

///|
test "operational exports expose stable top-level metrics" {
  let report = @moon-accesslog.analyze(
    "127.0.0.1 - - [10/Oct/2000:13:55:36 +0000] \"GET /a HTTP/1.1\" 200 10",
  )
  assert_true(report.to_env("web.api").contains("WEB_API_REQUESTS=1"))
  assert_true(report.to_summary_json().contains("\"unique_routes\":1"))
  assert_eq(report.unique_user_agent_count(), 1)
  assert_eq(report.unique_referrer_count(), 1)
  assert_eq(report.unique_protocol_count(), 1)
}
