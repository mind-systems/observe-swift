# Plan: Live smoke vs local Loki (required, guarded-skip)

## Context
Prove the real end-to-end path: a record emitted by `observe-swift` through the **default `URLSessionExporter`** actually lands in a running local Loki with the correct label set (`project` / `service_name` / `level`) and is queryable by `trace_id` as structured metadata. When Loki is unreachable the test must `XCTSkip` cleanly so CI without a backend stays green. Mirrors `backend/verify.sh` in idiomatic XCTest, driven through the public `import Observe` consumer path.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Reconnaissance summary

- **Transport under test is the real one.** `Observe.start` builds `URLSessionExporter(endpoint: options.endpoint)` when no exporter is injected (`Sources/Observe/Public/Runtime.swift`). `URLSessionExporter.export` POSTs the JSON body to `endpoint` verbatim with `Content-Type: application/json`, accepts **200 or 204**, and swallows all errors (`Sources/Observe/Export/URLSessionExporter.swift`). So `InitOptions.endpoint` must be the full OTLP path **`http://localhost:3100/otlp/v1/logs`** (not just the host), and the test injects **no** exporter — this is what exercises the live path.
- **Loki HTTP surface to mirror (from `backend/verify.sh`):**
  - Readiness: `GET http://localhost:3100/ready` → 200 when up.
  - Ingest: `POST /otlp/v1/logs` (done by the SDK, not the test).
  - Force flush: `POST http://localhost:3100/flush` (pushes head chunks to the store).
  - Query: `GET /loki/api/v1/query_range` with `query` (LogQL), `start`/`end` (epoch **nanoseconds**), `limit`. Response shape: `data.result[]`, each `{ "stream": {<labels>}, "values": [[ts, line], ...] }`.
- **Label policy (root `docs/backend.md`):** only `project`, `service_name`, `level` are index labels; everything else (incl. `trace_id`) is **structured metadata**. The OTLP resource attribute `service.name` materializes as the Loki label **`service_name`** (dots → underscores). `trace_id` is queryable via a structured-metadata filter `... | trace_id="<id>"` — `verify.sh` line 93 confirms this works against the SDK's top-level `LogRecord.traceId` field.
- **Live records use current timestamps.** `nowUnixNanoString()` stamps `Date()`-now (`Sources/Observe/Public/Logging.swift`), unlike the 2024 contract fixtures. So a `[now-1h, now+5m]` query range is correct; still call `/flush` + bounded-poll to absorb ingestion lag.
- **Known, unique-per-run `trace_id`.** Generate a random 32-hex trace id per run, build a `traceparent` (`00-<traceId>-<16hex span>-01`), `Observe.extract(from:)` → `TraceContext`, bind with the **synchronous** `Observe.withContext(ctx) { Observe.log(...) }` (same technique as `ConformanceTests.swift`). This makes the emitted `trace_id` both deterministic (we know the value to query by) and unique (isolates this run's record). `TraceContext`/`extract`/`withContext`/`DictionaryCarrier` are all public.
- **Guarded skip semantics:** probe `/ready` **first**, before `Observe.start`; if the probe fails (connection refused / timeout / non-200), `throw XCTSkip(...)`. An XCTest method that throws `XCTSkip` is reported skipped, not failed — so a machine without `make backend-up` stays green.
- **Linux/Vapor watch-point (task-03):** the test itself uses `URLSession.data(for:)` for probe/query, and the SDK uses it for export. On a Linux CI runner the async `URLSession` path may be unreliable; note it (the skip-when-unreachable guard already keeps such CI green, and the broker injects an `AsyncHTTPClient` exporter in production). No code change here.
- **Consumer path + isolation:** `import Observe` (NOT `@testable`), same note-13 guard as task 10. `Observe` is a process-global singleton; `tearDown` calls `await Observe.shutdown()`. Patterns to follow: `ConformanceTests.swift` (consumer-path import, `extract`+`withContext`, `waitUntil`), `PublicAPITests.swift` (`InitOptions`, `flush`, poll-then-assert).

## Tasks

### Phase 1: Test scaffolding + Loki HTTP helpers

- [x] **Task 1: Live-smoke test file, Loki client helpers, and skip guard**
  Files: `Tests/ObserveTests/LiveSmokeTests.swift`
  Create `final class LiveSmokeTests: XCTestCase` using **`import Observe`** (consumer path). Add:
  - Constants: `lokiBase = URL(string: "http://localhost:3100")!`, `otlpEndpoint = http://localhost:3100/otlp/v1/logs`.
  - `tearDown` calling `await Observe.shutdown()`.
  - `probeLokiOrSkip() async throws`: `GET lokiBase/ready` with a short (~2s) timeout via `URLSession.shared.data(for:)`; if the request throws or the status is not 200, `throw XCTSkip("Loki not reachable at \(lokiBase) — start it with 'make backend-up'; skipping live smoke")`. Optionally a couple of quick retries to tolerate a just-starting Loki, then skip.
  - `forceFlush() async`: `POST lokiBase/flush` (best-effort; ignore errors).
  - `queryRange(_ logql: String, sinceSeconds: Double = 3600, untilSeconds: Double = 300) async throws -> [[String: Any]]`: GET `loki/api/v1/query_range` with URL-encoded `query`, `start`/`end` as **nanosecond** epoch strings (computed from `Date().timeIntervalSince1970 * 1e9`), `limit=10`; decode JSON and return `data.result` as `[[String: Any]]` (empty array when absent).
  - `waitUntil(deadline:interval:condition:)` poll helper (copy the shape from `ConformanceTests.swift`).
  - `randomTraceId() -> String` (32 lowercase hex) and `randomSpanId() -> String` (16 lowercase hex) — derive from `UUID().uuidString` hex (strip dashes; concat two UUIDs for 32 / truncate for 16) so no crypto dependency is added.

### Phase 2: The smoke test

- [x] **Task 2: End-to-end emit → query-back assertion** (depends on Task 1)
  Files: `Tests/ObserveTests/LiveSmokeTests.swift`
  `testLiveSmokeToLoki() async throws`:
  1. `try await probeLokiOrSkip()` **first** — guarantees a clean skip when the backend is down, before any SDK state is created.
  2. `Observe.start(InitOptions(project: "observe-swift-smoke", service: "live-smoke", endpoint: otlpEndpoint))` — **no injected exporter** (uses the default `URLSessionExporter`); optionally a small `BatcherConfig(interval: .milliseconds(50))` so the flush is prompt.
  3. Build a per-run `traceId = randomTraceId()` + `spanId = randomSpanId()`; set `traceparent = "00-\(traceId)-\(spanId)-01"` on a `DictionaryCarrier`; `guard let ctx = Observe.extract(from: carrier)`. Inside `Observe.withContext(ctx) { Observe.log(.info, "live-smoke", attrs: ["run.id": traceId]) }`.
  4. `await Observe.flush()` then `await forceFlush()`.
  5. Bounded-poll (deadline ~15s, interval ~0.5s) the query
     `{project="observe-swift-smoke", service_name="live-smoke", level="info"} | trace_id="\(traceId)"`
     via `queryRange`, until `data.result` is non-empty.
  6. Assert results non-empty (`XCTFail` with a diagnostic if the poll times out — record was POSTed but not retrieved). From the first result's `stream` dict assert:
     - `stream["project"] == "observe-swift-smoke"`,
     - `stream["service_name"] == "live-smoke"` (confirms the `service.name` → `service_name` mapping),
     - `stream["level"] == "info"`,
     - `stream["trace_id"] == nil` — `trace_id` must **not** be an index label; the satisfied `| trace_id=` filter already proves it is queryable as structured metadata.

### Phase 3: Validation

- [x] **Task 3: Verify both guarded paths** (depends on Task 2)
  Files: (no source changes)
  - **Backend down:** with Loki not running, `swift test --filter LiveSmokeTests` → confirm the test reports **skipped** (not failed) and the run is green.
  - **Backend up:** `make backend-up` (from the root `observability/` repo), wait for `/ready`, then `swift test --filter LiveSmokeTests` → confirm the test **passes** and the record is retrieved with the correct labels and `trace_id`. Re-run the full `swift test` once to confirm no interference with the existing suite (global `Observe` singleton; serial XCTest execution).

## Commit Plan
- **Commit 1** (after tasks 1-2): "Add live smoke test against local Loki with guarded skip"

(Task 3 is validation only — no separate commit.)
