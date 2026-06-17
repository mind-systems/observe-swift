# Code Review — Contract conformance test (offline — required)

**Scope reviewed:** the only code change in the diff is the new test file
`Tests/ObserveTests/ConformanceTests.swift` (484 lines). The three `.ai-factory/`
files (`plan.md`, `plan.json`, `plan-review`) are planning artifacts, not code.

## Verification performed

- **Read the new test in full** and cross-checked every public symbol it touches
  against the actual SDK source:
  - `Level` is `public` (`Sources/Observe/Model/Level.swift`) — usable from the
    non-`@testable` `import Observe`. ✅
  - `DictionaryCarrier` and `Carrier.set(_:_:)` are `public` with the exact signature
    the test calls (`Sources/Observe/Context/Carrier.swift`). ✅
  - `Observe.log(_:_:attrs:)`, `extract(from:)`, the **synchronous** `withContext(_:_:)`
    overload, `flush()`, `shutdown()`, `InitOptions`, `BatcherConfig`, and the `Exporter`
    protocol are all public and match the call sites. The sync `withContext` overload is
    unambiguously selected because the call is not `await`-ed, so `Observe.log` runs while
    the `@TaskLocal` context is bound and `traceId`/`spanId`/`flags` are stamped. ✅
- **Built and ran the suite** (`swift test --filter ConformanceTests`): compiles on the
  consumer path and all 5 tests pass.
- **Ran the full package suite** (`swift test`): 75 tests, 0 failures — confirms the
  process-global `Observe` singleton causes no cross-class ordering interference
  (each test does `start` + `tearDown { shutdown }`, consistent with `PublicAPITests`).
- **Proved regression sensitivity** (the Done-when criterion — that the suite is not
  false-green): temporarily mutated `Level.severity` `INFO → INFOX`, which turned
  `testGoldenRecordConformance`, `testServiceStartConformance`, and
  `testLevelTableMatchesContract` red via the deep `NSDictionary` comparison and the
  level-table assertion; then reverted. Working tree confirmed clean afterward.

## Correctness assessment

- **Consumer-path import** (`import Observe`, not `@testable`) is correctly used — this is
  the structural guard the milestone asks for. The test never references an internal model
  type; it decodes captured payloads to `[String: Any]` / `NSDictionary` via
  `JSONSerialization`, exactly as the spec requires.
- **Deep-structure comparison** is sound: `assertDeepEqual` re-serializes both sides and
  compares as `NSDictionary`, which is recursive and array-order-sensitive. Object-key
  order is correctly treated as insignificant (WATCH-POINT #1 corollary), while attribute
  **array** order is additionally asserted explicitly (`level` first).
- **Volatile-field handling** is correct. `timeUnixNano`/`observedTimeUnixNano`/
  `service.instance.id` are normalized to a placeholder on both sides; the golden record's
  `traceId`/`spanId`/`flags` are made deterministic by binding the contract `traceparent`
  via `extract` + `withContext`, so they participate in the real comparison rather than
  being masked.
- **WATCH-POINT #1 coverage** is complete and correctly partitioned: the deep-equal tests
  normalize the time fields (so a number-vs-string time regression is *intentionally* not
  caught there), while `testJsonFieldShapes` asserts the raw JSON types directly
  (`timeUnixNano`/`observedTimeUnixNano`/`intValue` are `String`;
  `severityNumber`/`flags` are `NSNumber` and not `String`). Together they catch the
  "JSONEncoder emits a numeric field" regression the milestone names.
- **WATCH-POINT #3 coverage** is complete: `testLevelTableMatchesContract` asserts the
  test's token set exactly equals `levels.json`'s keys (no silent gap), then verifies
  `severityNumber`/`severityText` per token against the contract.
- **Pin guard** (`testContractPinnedToV012`) fails loudly with actionable remediation text
  if `levels.json` `version != "0.1.2"`.
- **No false-green paths:** every `findRecord` lookup that can miss is followed by an
  `XCTFail` guard; `waitUntil` timeouts surface as a failed lookup rather than a silent pass.

## Notes (non-blocking, no action required)

- Test isolation depends on XCTest's default serial execution plus `tearDown` shutting down
  the global singleton. This matches the established pattern in `PublicAPITests` and the
  full-suite run confirms it holds; flagged only for awareness if parallel test execution
  is ever enabled package-wide.
- `findRecord` returns the first record matching a body/eventName across all payloads. With
  the idempotent single `service.start` and unique bodies used here there is no ambiguity.

No bugs, security issues, or correctness problems found. The suite is green against
`observe-contract@v0.1.2` and demonstrably fails on a field-shape/level regression.

REVIEW_PASS
