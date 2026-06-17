# Plan: Contract conformance test (offline — required)

## Context
Prove `observe-swift` serializes exactly what the frozen contract `observe-contract@v0.1.2` pins — golden log record, `service.start` marker, level table, and the WATCH-POINT #1 JSON field shapes — with no live backend, driven entirely through the public `import Observe` consumer path.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Reconnaissance summary

- **SDK is single-module `Observe`**; public surface in `Sources/Observe/Public/`. Model types (`LogRecord`, `ExportLogsServiceRequest`, `KeyValue`, `AnyValue`, `Level`, `Resource`) are **internal** — the conformance test must NOT decode into them. It decodes captured payloads to `NSDictionary`/`[String: Any]` via `JSONSerialization`.
- **Consumer-path public API available to the test:** `Observe.start(InitOptions)`, `Observe.log(_:_:attrs:)`, `Observe.withSpan`, `Observe.withContext(_:_:)`, `Observe.extract(from:)`, `Observe.flush()`, `Observe.shutdown()`, the public `Exporter` protocol, `InitOptions`, `BatcherConfig`, `Carrier` protocol.
- **Capturing transport:** the public `Exporter` protocol (`func export(_ body: Data) async`) is the seam. Define a local `actor CapturingExporter: Exporter` in the test file that appends every `Data` payload — same pattern as `SpyExporter` in `Tests/ObserveTests/BatcherTests.swift`, but defined fresh so the conformance file stays on the plain `import Observe` consumer path.
- **Reproducing the golden record's exact trace ids:** `Observe.extract(from:)` parses a W3C `traceparent` and `Observe.withContext(ctx) { ... }` binds it ambiently, so `log` stamps `traceId`/`spanId`/`flags` deterministically. Use `traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01` to match `golden-record.json`. `DictionaryCarrier` may not be public — if it is, use it; otherwise define a tiny test `Carrier` conformer (the `Carrier` protocol is public).
- **Volatile fields** that differ from the fixtures every run: `timeUnixNano`, `observedTimeUnixNano`, and resource `service.instance.id` (fresh `UUID()` per `start`). Trace/span/flags are made deterministic via `withContext`. Normalize the three volatile fields to a constant placeholder on both sides before deep-comparing.
- **Fixture location:** `swift test` has no resource bundle wired in `Package.swift`. Locate the contract dir from the test source path: walk up from `URL(fileURLWithPath: #filePath)` (`Tests/ObserveTests/ConformanceTests.swift`) to the package root, then `contract/golden-record.json`, `contract/fixtures/service-start.json`, `contract/levels.json`. No `Package.swift` change required.
- **Test target isolation:** `Observe` is a process-global singleton (`ObserveState.shared`); call `await Observe.shutdown()` in `tearDown` so each test method starts clean. Locate the target record inside captured payloads by `body`/`eventName` filtering (mirrors existing helpers in `PublicAPITests.swift`), since batching may co-locate the `service.start` marker with later logs.
- Existing examples to follow: `EncodingTests.swift` (JSONSerialization type assertions, `obj["x"] is String` / `is NSNumber`), `PublicAPITests.swift` (`waitUntil` poll helper, `InitOptions` with injected exporter + small `BatcherConfig`, decode helpers), `BatcherTests.swift` (`SpyExporter` actor shape).

## Tasks

### Phase 1: Test scaffolding

- [x] **Task 1: Conformance test file, capturing exporter, and shared helpers**
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  Create `final class ConformanceTests: XCTestCase` using **`import Observe`** (NOT `@testable import` — this is the consumer-path guard for a future core+public split missing `@_exported import`). Add:
  - `actor CapturingExporter: Exporter` recording every `export(_:)` payload into `[Data]` (public-protocol conformance only).
  - A `waitUntil(deadline:interval:condition:)` poll helper (copy the shape from `PublicAPITests.swift`).
  - `tearDown` calling `await Observe.shutdown()`.
  - A `defaultOptions(exporter:)` builder returning `InitOptions(project: "example-project", service: "example-service", endpoint: URL(string: "http://localhost:3100")!, exporter:, batch: BatcherConfig(maxBatch: 100, maxQueue: 2048, interval: .milliseconds(50)))` — project/service chosen to match the fixtures' `example-project`/`example-service`.
  - `contractDir()` resolving the `contract/` directory from `#filePath` (walk up to package root), plus `loadFixtureObject(_ relativePath:) -> [String: Any]` decoding a fixture file with `JSONSerialization`.
  - `decodeObject(_ data: Data) -> [String: Any]` for captured payloads.
  - `normalizeVolatile(_ obj: inout ...)` (or a returning variant) that, given a decoded OTLP request dict, replaces every `timeUnixNano`/`observedTimeUnixNano` value and the `service.instance.id` resource-attribute value with a fixed placeholder string, recursing into `resourceLogs → scopeLogs → logRecords` and `resource.attributes`. Use `NSDictionary`/`NSArray` deep equality for the final compare.

### Phase 2: Conformance assertions

- [x] **Task 2: Submodule pin guard** (depends on Task 1)
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  `testContractPinnedToV012`: load `contract/levels.json`, assert its `version` field equals `"0.1.2"`. `XCTFail` with a loud message (naming the expected vs actual tag and instructing `git submodule update`) if it differs, so running the suite against any other submodule tag fails immediately rather than silently validating against the wrong oracle.

- [x] **Task 3: Golden record structural conformance** (depends on Task 1)
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  `testGoldenRecordConformance`: start the SDK with a `CapturingExporter`; wait for and then ignore the `service.start` marker. `extract` a `TraceContext` from `traceparent: 00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01`, then inside `Observe.withContext(ctx) { Observe.log(.info, "order placed", attrs: ["order.id": "A-1024"]) }`. Flush, capture, decode the payload, and locate the log record whose body is `"order placed"`. Build a single-record OTLP request dict from it (or normalize the whole captured request), normalize the volatile fields, normalize the same fields in the loaded `golden-record.json`, and assert deep `NSDictionary` equality. Additionally assert the decoded `attributes` **array** is `level` first then `order.id` (arrays preserve order even though object keys do not).

- [x] **Task 4: service.start marker structural conformance** (depends on Task 1)
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  `testServiceStartConformance`: start the SDK, wait for the marker (`eventName == "service.start"`), capture and decode it, normalize volatile fields, and assert deep `NSDictionary` equality against the normalized `fixtures/service-start.json`. Explicitly assert the record carries `eventName: "service.start"`, body `service.start`, and the `attributes` array ordered `level` (`info`) then `event.name` (`service.start`), with no `traceId`/`spanId`/`flags` keys present.

- [x] **Task 5: WATCH-POINT #1 — JSON field-shape assertions** (depends on Task 1)
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  `testJsonFieldShapes`: drive one `Observe.log(.info, "shape", attrs: ["count": 7])` (the int attribute exercises `AnyValue.intValue`), flush, and inspect the **raw** decoded JSON of the located record via `JSONSerialization`:
  - `timeUnixNano` and `observedTimeUnixNano` are `String` (`is String`).
  - the `count` attribute's `intValue` is a `String`, not a number.
  - `severityNumber` is an `NSNumber` and **not** a `String`.
  - bind a span (`withContext` from a `traceparent` with flags `01`) so `flags` is present, and assert `flags` is an `NSNumber` and not a `String`.
  This is the diff that catches Swift's `JSONEncoder` emitting a numeric field by accident.

- [x] **Task 6: WATCH-POINT #3 — level table conformance** (depends on Task 1)
  Files: `Tests/ObserveTests/ConformanceTests.swift`
  `testLevelTableMatchesContract`: load `contract/levels.json`. For each of the six tokens (`trace`, `debug`, `info`, `warn`, `error`, `fatal`) emit one `Observe.log(<level>, "<token>")`, flush, decode the corresponding record, and assert its `severityNumber` and `severityText` equal the contract's values for that token. Assert all six are covered (no token in `levels.json` left unverified).

### Phase 3: Validation

- [x] **Task 7: Run suite and confirm regression sensitivity** (depends on Tasks 2–6)
  Files: (no source changes)
  Run `swift test` and confirm the full conformance suite is green against `observe-contract@v0.1.2`. Then manually validate regression sensitivity per the Done-when criterion: temporarily flip a field shape in `Sources/Observe/Model/LogRecord.swift` (e.g. declare `timeUnixNano` as `Int` so it encodes as a JSON number), confirm `testJsonFieldShapes`/`testGoldenRecordConformance` go red, then **revert** the change. Do not commit any deliberate-regression code — this step only proves the suite fails loudly on a field-shape regression.

## Commit Plan
- **Commit 1** (after tasks 1-2): "Add offline contract conformance test scaffolding and submodule pin guard"
- **Commit 2** (after tasks 3-6): "Assert golden record, service.start, JSON field shapes, and level table against contract v0.1.2"

(Task 7 is validation only — no separate commit.)
