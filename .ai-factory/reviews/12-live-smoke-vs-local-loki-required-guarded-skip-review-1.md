# Code Review — Live smoke vs local Loki (required, guarded-skip)

**Scope reviewed:** the only code change in the diff is the new test file
`Tests/ObserveTests/LiveSmokeTests.swift` (244 lines). The three `.ai-factory/`
files (`plan.md`, `plan.json`, `plan-review`) are planning artifacts, not code.

## Verification performed

- **Read the new test in full** and cross-checked every public symbol it uses against
  the SDK's public surface:
  - `InitOptions(project:service:endpoint:batch:)` — valid; `exporter`/`onError` default,
    so the real `URLSessionExporter(endpoint:)` is used (`Sources/Observe/Public/Runtime.swift`). ✅
  - `BatcherConfig(interval: .milliseconds(50))` — valid; `maxBatch`/`maxQueue` default,
    `interval` is a `Duration` (`Sources/Observe/Export/BatcherConfig.swift`). ✅
  - `DictionaryCarrier` + `Carrier.set(_:_:)`, `Observe.extract(from:)`, the **synchronous**
    `Observe.withContext(_:_:)`, `Observe.log`, `Observe.flush`, `Observe.shutdown` — all
    public and matching the call sites. ✅
- **Built and ran with Loki UP** (`make backend-up` already running): `testLiveSmokeToLoki`
  **passed** (reported "passed", not "skipped") — so the full assertion path ran for real:
  probe → emit through the default `URLSessionExporter` → `Observe.flush()` → Loki `/flush`
  → `query_range` round-trip → label assertions (`project` / `service_name` / `level`) and
  the `/loki/api/v1/labels` policy check (`trace_id` absent from index labels). This proves
  the end-to-end path, the `service.name → service_name` mapping, and `trace_id` queryable
  as structured metadata via `| trace_id="..."`.
- **Ran the full suite** (`swift test`): 76 tests, 0 failures — the new network-touching
  test does not interfere with the existing offline suite (global `Observe` singleton +
  serial XCTest execution; `tearDown` shuts the SDK down between tests).
- **Confirmed working tree is clean** afterward (the test writes a record to Loki by design,
  like `backend-verify`, but makes no repo changes).

## Correctness assessment

- **Guarded skip is structurally sound.** `probeLokiOrSkip()` makes 3 bounded attempts
  (2 s timeout, 200 ms pause between) and `throw XCTSkip(...)` on failure. Thrown from a
  `try await` inside the `async throws` test method, `XCTSkip` propagates to the XCTest
  runner and is recorded as *skipped* (green), not failed — exactly the required behavior
  for CI without a backend. The probe runs **before** `Observe.start`, and `tearDown`'s
  `Observe.shutdown()` is a safe pre-init no-op, so the skip path cannot crash or leak state.
- **Deterministic + unique run isolation.** A fresh random 32-hex `traceId` per run is bound
  via `extract`+`withContext`, so the emitted `trace_id` is both known (queryable) and unique.
  The query's `| trace_id="\(traceId)"` pipeline filter isolates this run's record even though
  the `project="observe-swift-smoke"` series accumulates across runs — `results.first.stream`
  is therefore guaranteed to be this run's record.
- **Query window is correct.** Live records carry current timestamps (`nowUnixNanoString()`),
  and the window is `[now-1h, now+5m]` in epoch nanoseconds — comfortably covering the record.
  `/flush` + a 15 s bounded poll (0.5 s interval) absorb ingestion lag.
- **No false-green paths.** `queryRange` returns `[]` on any decode/transport failure, which
  keeps `waitUntil` polling; a timeout leaves `results` empty and triggers an `XCTFail` with a
  diagnostic (LogQL + trace_id + endpoint). The success path requires a non-empty result with
  a `stream` dict carrying the three expected label values.
- **LogQL URL encoding** of the query (`{`, `}`, `"`, spaces, `|`) is handled by
  `URLComponents.queryItems`; confirmed working against real Loki (the live run passed).
- **Security:** localhost-only HTTP, no secrets, no untrusted input in the LogQL (all values
  are test-controlled constants / self-generated hex). No concerns.

## Notes (non-blocking, no action required)

- **Justified deviation from the plan (improvement):** the plan asserted
  `stream["trace_id"] == nil`; the implementation instead asserts the index-label policy
  against `/loki/api/v1/labels`. This is more authoritative — the code comment correctly notes
  that a Loki 3.x `query_range` `stream` dict can include per-entry structured metadata, so a
  `stream`-based absence check could be flaky, whereas `/labels` lists only TSDB-indexed names.
  Good call; well documented.
- The `attrs: ["run.id": traceId]` attribute is not used by the query (lookup is by
  `trace_id`). Harmless — it serves as a secondary structured-metadata discriminator. No change
  needed.

No bugs, security issues, or correctness problems found. The live path passes end-to-end
against a running Loki with the correct label set and `trace_id`, and the unreachable path
skips cleanly.

REVIEW_PASS
