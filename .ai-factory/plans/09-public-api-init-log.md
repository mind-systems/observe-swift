# Plan: Public API — `init` + `log` (+ flush/shutdown, and the public correlation/propagation surface)

## Context
Wire every prior layer into the minimal public surface a host actually calls, under the existing `public enum Observe {}` namespace in `Sources/Observe/Public/`. `Observe.start(_:)` builds the resource + exporter + batcher and emits the `service.start` marker; `Observe.log(_:_:attrs:)` builds a `LogRecord`, stamps the active trace/span, and enqueues — **never throwing, even pre-init**; `Observe.flush()`/`shutdown()` drain. This task also surfaces the already-built `withSpan`/`inject`/`extract` publicly (see decision #6).

Builds on (all present, reviewed, currently `internal`):
- Model: `LogRecord`, `LogRecord.attributes(level:extra:)` (level-first), `AnyValue`/`KeyValue`, `Level` (`severityNumber`/`severityText`/`rawValue`), `Resource`, `makeResourceConfig(project:service:)` (generates the `UUID` instance id).
- Export: `Exporter` (public), `URLSessionExporter` (public), `Batcher(exporter:resource:config:)` with `nonisolated enqueue`, `flush()`, `shutdown()`; `BatcherConfig` (public). **Note:** `Batcher.init` launches a process-lifetime timer `Task` — so a batcher must only ever be constructed on a *successful, first* init (decision #2).
- Context: `getActiveContext()`, `withSpan`, `inject`/`extract`, `runWithContext`, `TraceContext`, `Carrier`/`DictionaryCarrier`.

Oracle: `contract/fixtures/service-start.json` (service.start shape) and `contract/golden-record.json` (log shape: `traceId`/`spanId`/`flags` are **record fields**, attributes are `level`-first).

## Settings
- Testing: yes (DoD is behavioral — `service.start` equals the fixture shape, `log` records carry the active trace/span and pass conformance, both never throw incl. pre-init, surface reachable via `import Observe`)
- Logging: minimal
- Docs: no

## Key design decisions (read before implementing)

1. **`Level` must become `public`.** `log(_ level: Level, …)` is public, so its parameter type must be public. Promote `enum Level` → `public enum Level` (cases become public automatically); keep the `severity` table and `severityNumber`/`severityText` **internal** (implementation detail, still reachable in-module). `Level` cannot move to `Public/` (Model depends on it, and `Model/ → nothing internal`), so it stays in `Model/` but public — the one Model type that is also public-API vocabulary. Flag this as a deliberate, minimal access change.

2. **Global runtime behind a lock, with lazy first-wins construction.** `log` must be a **synchronous, non-throwing, non-blocking** free call (the broker's `actor Logger` calls it inline). An actor would force `await`. Use an `@unchecked Sendable` holder with an `NSLock`-guarded `var runtime: Runtime?` (`NSLock` is Foundation, cross-platform incl. Linux/Vapor — `OSAllocatedUnfairLock` is Darwin-only, avoid). `log` copies the `Batcher` reference (a `Sendable` actor) under the lock and calls `nonisolated enqueue` **outside** the lock. **Crucially, the exporter/batcher/`Runtime` are constructed lazily inside a closure run under the lock only when `runtime == nil`** — so a losing second `start` never instantiates a `Batcher` (which would leak an orphan timer `Task`, since `Batcher.init` starts a never-cancelled timer). `Runtime` is `struct { let batcher: Batcher; let onError: (@Sendable (Error) -> Void)? }` (the resource lives inside the batcher — `log` does not need it).

3. **`service.start` is emitted unstamped, matching the fixture shape; severities derived from `Level.info`.** Build the record directly (no `getActiveContext` stamping — the fixture has no `traceId`/`spanId`/`flags`): `severityNumber = Level.info.severityNumber`, `severityText = Level.info.severityText` (single-sourced from the level table rather than literal `9`/`"INFO"`), `eventName "service.start"`, `body .string("service.start")`, attributes `LogRecord.attributes(level: .info, extra: [KeyValue("event.name", string: "service.start")])` (→ `level` first, then `event.name`). The **dynamic** fields — `timeUnixNano`/`observedTimeUnixNano` (now) and `service.instance.id` (fresh UUID) — are runtime values; full byte/structure equality vs the fixture with dynamic-field substitution is the task-10 conformance job. This task asserts the static shape + well-formed dynamic fields.

4. **`log` never throws; pre-init drops silently (no diagnostic).** Pre-init (`runtime == nil`) → drop and return. There is **no** `onError` to notify pre-init (it arrives via `InitOptions`, which doesn't exist yet), so there is no `logBeforeInit` diagnostic — do **not** define a dead error case for it. Post-init → build the record and `enqueue`; any internal issue is swallowed. No path throws or `await`s.

5. **`attrs: [String: Any]?` → `AnyValue` conversion + reserved `level`.** Convert each value with this type-switch order: **`Bool` first** (to dodge `NSNumber` bridging where a boolean also matches `Int`), then integer types (`Int`/`Int64` → `.int(Int64)`), then `Double`, then `String`, else `.string(String(describing:))`. **Drop any `level` key** from `attrs` (the SDK's canonical `level` attribute wins) and notify `onError(ObserveError.reservedAttributeOverridden("level"))`. The dict is unordered, which is fine: only `level`-first is required (conformance compares attribute structure, not extra-attr order). Conversion happens synchronously before the `Sendable` `LogRecord` is handed to the batcher, so the non-`Sendable` `[String: Any]` never crosses an isolation boundary.

6. **Surface `withSpan`/`inject`/`extract` publicly here (milestone-DoD; flagged).** Note 08's literal "Done when" lists only init/log/flush/shutdown, but the **milestone** DoD requires the public API to include `withSpan`/`inject`/`extract`, and tasks 06/07 explicitly deferred their public exposure to "task 08" — no later task covers it. So this plan adds them as a distinct phase. Expose them as `public static` methods on `Observe` delegating to the internal implementations, and promote the types that appear in those signatures — `TraceContext`, `Carrier`, `DictionaryCarrier` — to `public`. (This intentionally reverses review-05's "`TraceContext` internal" for the public boundary.) Binding an extracted context is exposed as `Observe.withContext(_:_:)` wrapping internal `runWithContext` (which stays internal — there is no `Observe.runWithContext` member, so no shadowing). **If the reviewer prefers this as a separate milestone, Phase 3 + its test-migration step lift out wholesale.**

7. **`timeUnixNano`:** `String(UInt64((Date().timeIntervalSince1970 * 1_000_000_000).rounded()))` — Foundation is already in use (UUID/JSONEncoder). Effective precision is ~µs at the current epoch (Double mantissa), which is fine for log ordering; the value is a valid decimal-ns string. (A `clock_gettime(CLOCK_REALTIME)` path gives exact ns but needs a `Darwin`/`Glibc` import shim — not worth it for v0.)

8. **Module-name == namespace-name collision → the internal `withSpan`/`inject`/`extract` MUST be renamed (critical compile/recursion trap).** The SwiftPM module is named `Observe` *and* the public namespace is `public enum Observe`. A wrapper `public extension Observe { static func withSpan(...) { withSpan(...) } }` resolves the unqualified inner `withSpan` to the **enclosing static member → infinite recursion** (compiles silently), and the usual `Observe.withSpan` module-qualification **does not escape it** because `Observe` names both the module and the enum. Therefore **rename the three internal free functions** to `withSpanInternal` / `injectInternal` / `extractInternal`; the public `Observe.withSpan`/`inject`/`extract` delegate to those distinct names. `runWithContext` and `getActiveContext` are **not** renamed (no public member shadows them, so unqualified calls resolve to the globals correctly). This rename forces a test migration — see Task 5's migration step.

## Tasks

### Phase 1: Public vocabulary

- [x] **Task 1: `InitOptions` + `ObserveError` + promote `Level` to public**
  Files: `Sources/Observe/Public/InitOptions.swift`, `Sources/Observe/Public/ObserveError.swift`, `Sources/Observe/Model/Level.swift`
  - `public struct InitOptions: Sendable` with public `var project: String`, `var service: String`, `var endpoint: URL`, `var exporter: Exporter? = nil`, `var batch: BatcherConfig? = nil`, `var onError: (@Sendable (Error) -> Void)? = nil`; hand-written `public init(...)` with those defaults (synthesized memberwise init is `internal`). Import `Foundation` for `URL`.
  - `public enum ObserveError: Error { case alreadyInitialized; case reservedAttributeOverridden(String) }` — **no `logBeforeInit`** (decision #4).
  - Edit `Level`: `public enum Level: String, CaseIterable`. Keep `severity`, `severityNumber`, `severityText` **internal**. Cases are public via the public enum. Add a one-line doc comment.

### Phase 2: Runtime + init/log/flush/shutdown

- [x] **Task 2: Runtime holder + `Observe.start` (init)** (depends on Task 1)
  Files: `Sources/Observe/Public/Runtime.swift`
  - `struct Runtime { let batcher: Batcher; let onError: (@Sendable (Error) -> Void)? }` (internal).
  - `final class ObserveState: @unchecked Sendable` singleton (`static let shared`) with `private let lock = NSLock()` and `private var runtime: Runtime?`. Methods:
    - `func install(_ make: () -> Runtime) -> (runtime: Runtime, didInstall: Bool)` — under the lock: if `runtime == nil`, call `make()` (lazy construction — decision #2), store it, return `(new, true)`; else return `(existing, false)` **without calling `make()`** (so no orphan batcher).
    - `var current: Runtime? { lock.withLock { runtime } }`
    - `func clear() { lock.withLock { runtime = nil } }`
    - Import `Foundation` (`NSLock`).
  - `public extension Observe { static func start(_ options: InitOptions) }`:
    - `let (rt, didInstall) = ObserveState.shared.install { let resource = makeResourceConfig(project: options.project, service: options.service).resource(); let exporter = options.exporter ?? URLSessionExporter(endpoint: options.endpoint); let batcher = Batcher(exporter: exporter, resource: resource, config: options.batch ?? BatcherConfig()); return Runtime(batcher: batcher, onError: options.onError) }`
    - `guard didInstall else { options.onError?(ObserveError.alreadyInitialized); return }` (first wins; second builds nothing).
    - On first install, emit `service.start`: `rt.batcher.enqueue(makeServiceStartRecord())` (decision #3), **outside** the lock. Never throws.

- [x] **Task 3: `Observe.log` + `flush`/`shutdown` + record builders** (depends on Task 2)
  Files: `Sources/Observe/Public/Logging.swift`
  - `public extension Observe { static func log(_ level: Level, _ message: String, attrs: [String: Any]? = nil) }`:
    - `guard let rt = ObserveState.shared.current else { return }` (pre-init silent drop, decision #4).
    - Convert `attrs` (decision #5), dropping `level` (notify `rt.onError?(.reservedAttributeOverridden("level"))` on collision).
    - `let ctx = getActiveContext()`; build `LogRecord(timeUnixNano: now, observedTimeUnixNano: now, severityNumber: level.severityNumber, severityText: level.severityText, body: .string(message), attributes: LogRecord.attributes(level: level, extra: extras), traceId: ctx?.traceId, spanId: ctx?.spanId, flags: ctx?.traceFlags, eventName: nil)` where `now = nowUnixNanoString()` (decision #7). (When `ctx == nil`, the optional fields are omitted in JSON.)
    - `rt.batcher.enqueue(record)` — `nonisolated`, non-blocking. Never throws/awaits.
  - Internal helpers in this file: `makeServiceStartRecord() -> LogRecord` (decision #3), `nowUnixNanoString() -> String` (decision #7), and the converter `func anyValue(_ v: Any) -> AnyValue` (decision #5).
  - `public extension Observe { static func flush() async; static func shutdown() async }`: `flush` → `await ObserveState.shared.current?.batcher.flush()` (no-op pre-init). `shutdown` → `await ObserveState.shared.current?.batcher.shutdown()` then `ObserveState.shared.clear()` (a shut-down SDK is uninitialized; lets a host — and tests — re-init). Both never throw.

### Phase 3: Public correlation/propagation surface (decision #6 — flagged, separable)

- [x] **Task 4: Rename internal `withSpan`/`inject`/`extract`; add public wrappers; promote `TraceContext`/`Carrier`/`DictionaryCarrier`** (depends on Task 1)
  Files: `Sources/Observe/Context/{Span,Propagation,Carrier,TraceContext}.swift`; new `Sources/Observe/Public/Correlation.swift`
  - **Rename (decision #8):** internal `withSpan` → `withSpanInternal` (`Context/Span.swift`), `inject` → `injectInternal`, `extract` → `extractInternal` (`Context/Propagation.swift`). Keep their bodies/signatures otherwise unchanged. Do **not** rename `runWithContext`/`getActiveContext`.
  - **Promote to `public`** (no behavior change): `TraceContext` (the struct and its `traceId`/`spanId`/`traceFlags` become `public let`; **no public init needed** — hosts obtain a `TraceContext` from `extract` and never construct one; the synthesized memberwise init stays `internal` for in-module use); `Carrier` (protocol + its two requirements); `DictionaryCarrier` (struct + `init`/`get`/`set`/`storage`).
  - **`Sources/Observe/Public/Correlation.swift`** — `public extension Observe`:
    - `static func withSpan<T: Sendable>(_ name: String? = nil, _ body: @Sendable () async throws -> T) async rethrows -> T { try await withSpanInternal(name, body) }`
    - `static func inject(into carrier: inout some Carrier) { injectInternal(&carrier) }`
    - `static func extract(from carrier: some Carrier) -> TraceContext? { extractInternal(carrier) }`
    - `static func withContext<T: Sendable>(_ ctx: TraceContext, _ body: @Sendable () async throws -> T) async rethrows -> T { try await runWithContext(ctx, body) }` plus a sync overload wrapping the sync `runWithContext` — so a host can bind an extracted inbound context without `runWithContext` itself being public.

### Phase 4: Tests

- [x] **Task 5: Migrate existing tests to renamed symbols + Public-API tests** (depends on Tasks 2–4)
  Files (migrate): `Tests/ObserveTests/CorrelationTests.swift`, `Tests/ObserveTests/PropagationTests.swift`; Files (new): `Tests/ObserveTests/PublicAPITests.swift` (`@testable import Observe`), `Tests/ObserveTests/PublicSurfaceTests.swift` (plain `import Observe`).
  - **Migration (required by decision #8's rename, or the build breaks):** update `CorrelationTests.swift` calls `withSpan { … }` → `withSpanInternal { … }`; update `PropagationTests.swift` calls `inject(into:)`/`extract(from:)` → `injectInternal(&…)`/`extractInternal(…)`. (`runWithContext`/`getActiveContext` calls are unchanged.) These tests keep exercising the internal layer directly; the public wrappers get their own coverage in `PublicSurfaceTests`.
  - **Determinism (required):** `Batcher.enqueue` is fire-and-forget and `flush()` is **not** a barrier against not-yet-run append Tasks (the public API only has `enqueue`). So every "record present" assertion must **poll the spy until the expected record/count appears, with a timeout** (define a small `waitUntil(deadline:condition:)` poll helper in the test file) — never assert after a single `await Observe.flush()`.
  - **Failure-safe reset (required):** reset global state in `override func tearDown() async { await Observe.shutdown() }` (or `addTeardownBlock`/`defer`) so a failed assertion mid-test does not leak initialized state into the next test. Reuse the existing `actor SpyExporter` from `BatcherTests.swift` (same test module) to capture/decode payloads; decode bodies as `ExportLogsServiceRequest` → `resourceLogs[0].scopeLogs[0].logRecords`.
  - **`service.start` shape:** after `Observe.start(InitOptions(exporter: spy, …))`, poll until a record with `eventName == "service.start"` appears; assert `severityNumber == Level.info.severityNumber`, `severityText == Level.info.severityText`, `body == .string("service.start")`, `attributes[0]` is `level`/`info` and `attributes[1]` is `event.name`/`service.start`; resource attributes are `project`/`service.name`/`service.instance.id` (instance.id a valid `UUID`), and `timeUnixNano` is a non-empty decimal string.
  - **`log` shape + no context:** `Observe.log(.warn, "hello", attrs: ["order.id": "A-1024"])`; poll; assert `severityNumber`/`severityText` for `.warn`, `body == .string("hello")`, attributes `level` first then `order.id`, and `traceId`/`spanId`/`flags` absent outside a span.
  - **Trace stamping:** `await Observe.withSpan { Observe.log(.info, "in span") }`; poll; assert that record carries non-nil `traceId` (32-hex), `spanId` (16-hex), `flags == 1`.
  - **Reserved `level` key:** `Observe.log(.info, "m", attrs: ["level": "bogus"])`; poll; assert the emitted `level` attribute is canonical `info` (not `bogus`) and `onError` was invoked with `reservedAttributeOverridden`.
  - **attrs type conversion:** attrs `["s": "x", "i": 7, "b": true, "d": 1.5]` → assert each encodes as `stringValue`/`intValue`(decimal string)/`boolValue`/`doubleValue` respectively (Bool not coerced to int).
  - **Never throws incl. pre-init:** before any `start`, `Observe.log(.error, "pre")` returns normally and nothing is exported; `await Observe.flush()`/`shutdown()` pre-init are safe no-ops.
  - **Idempotent init:** two `Observe.start(...)` calls → second invokes `onError(alreadyInitialized)` and emits **no** second `service.start` (exactly one in the spy after polling).
  - **Public reachability (`PublicSurfaceTests`, plain `import Observe`):** reference `Observe.start`/`log`/`flush`/`shutdown`/`withSpan`/`inject`/`extract`/`withContext`, `InitOptions`, `Level`, `TraceContext`, `Carrier`, `DictionaryCarrier`, `ObserveError` — a compile-time guarantee the consumer path is reachable without `@testable`; round-trip `Observe.inject`→`Observe.extract` over a `DictionaryCarrier` through the public methods.
