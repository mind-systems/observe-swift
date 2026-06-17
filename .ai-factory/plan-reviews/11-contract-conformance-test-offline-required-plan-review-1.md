# Plan Review: Contract conformance test (offline — required)

**Plan:** `.ai-factory/plans/11-contract-conformance-test-offline-required.md`
**Files Reviewed:** plan + targeted source (`Public/`, `Model/`, `Export/`, `Context/`), contract fixtures, existing test helpers
**Risk Level:** 🟢 Low

## Context Gates

- **Architecture (`../.ai-factory/ARCHITECTURE.md`):** PASS. The plan reinforces the OTLP-boundary contract (decoded-structure comparison against frozen fixtures, no backend coupling). The `import Observe` consumer-path guard directly upholds principle #4 (uniform public surface) and the single-module note-13 invariant.
- **Rules (`../.ai-factory/RULES.md`):** WARN — file not present; no project rule overrides to apply. No `skill-context/aif-review/SKILL.md` present either.
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS. This plan implements the milestone task *"Contract conformance test (offline — required)"* verbatim, including the WATCH-POINT #1 (string vs number shapes), WATCH-POINT #3 (level table), `import Observe` consumer path, decoded-structure comparison, and submodule-pin guard. Strong linkage.

## Verification Against the Codebase

Every assumption the plan makes was checked against source and holds:

- **Public surface is sufficient for `import Observe`.** Confirmed public: `Observe.start/log/withSpan/withContext/inject/extract/flush/shutdown`, `InitOptions`, `BatcherConfig` (incl. its memberwise `init`), `Exporter`, `Carrier`, `DictionaryCarrier`, `TraceContext`, `Level`. The test compiles on the consumer path without `@testable`.
- **`Exporter` seam matches.** `protocol Exporter: Sendable { func export(_ body: Data) async }` — the `CapturingExporter` pattern is valid; mirrors `SpyExporter` in `BatcherTests.swift`.
- **Model types are internal** (`LogRecord`, `ExportLogsServiceRequest`, `AnyValue`, `KeyValue`, `Resource`) — the plan correctly mandates `JSONSerialization` → `[String: Any]` instead of decoding into them.
- **Deterministic trace ids** via `extract` + `withContext` are real and correct. `extractInternal` parses `traceparent`, flags `01` → `traceFlags: 1`, and `log` stamps `traceId/spanId/flags` from the active context — matching `golden-record.json` (`flags: 1`, the exact ids).
- **Resource attribute array order matches the fixtures.** `ResourceConfig.resource()` emits `[project, service.name, service.instance.id]` — identical order to both `golden-record.json` and `fixtures/service-start.json`, so whole-structure `NSArray` deep equality will hold (after instance-id normalization).
- **Volatile fields identified correctly.** `nowUnixNanoString()` (per-run) and `UUID().uuidString` instance id (per-`start`) are the only non-deterministic fields; trace/span/flags are pinned via `withContext`. Normalizing those three on both sides is the right strategy. (Note: `UUID().uuidString` is uppercase while the fixture is lowercase — harmless because the plan normalizes `service.instance.id` to a placeholder on both sides.)
- **Field shapes (WATCH-POINT #1) are as asserted.** `AnyValue.int` encodes `intValue` as a decimal **String**; `timeUnixNano/observedTimeUnixNano` are `String`; `severityNumber`/`flags` are `Int` → JSON numbers (`NSNumber`). The Task 5 assertions are correct.
- **Level table matches.** `Level.severity` equals `levels.json` exactly (numbers 1/5/9/13/17/21, uppercase text). `levels.json.version == "0.1.2"` — the Task 2 pin guard will pass against the currently pinned submodule (`git submodule status` confirms `contract (v0.1.2)`).
- **`eventName` omission** is via `encodeIfPresent` — absent on the order-placed record (matches golden), present on `service.start` (matches fixture).
- **Test helper shapes exist to copy:** `waitUntil` poll helper (`PublicAPITests.swift`), `SpyExporter` actor (`BatcherTests.swift`), `JSONSerialization` type assertions (`EncodingTests.swift`), `tearDown { await Observe.shutdown() }`. The `defaultOptions` shape (`maxBatch: 100, interval: .milliseconds(50)`) mirrors the working `PublicAPITests` config.
- **Singleton isolation handled.** `ObserveState.shared` is process-global; `shutdown()` calls `clear()` allowing re-`start`. `tearDown` cleanup is correct and necessary.

## Critical Issues

None. The plan is implementable as written.

## Minor Notes (non-blocking)

1. **Attribute-array ordering relies on single extra attributes — and the plan already does this.** `Observe.log` iterates the `attrs` Swift dictionary, whose order is nondeterministic. The plan dodges this correctly by using exactly one extra attribute everywhere (`order.id`, `count`) so the resulting array is deterministically `[level, extra]`. Keep that constraint — do not add a multi-key `attrs` to any conformance assertion that checks array order.

2. **`withContext { Observe.log(...) }` overload resolution.** Both a sync (`() throws -> T`) and async (`@Sendable () async throws -> T`) `withContext` overload exist. The body in Task 3 is synchronous, so the sync overload should be selected, but if the compiler reports ambiguity inside the async test method, disambiguate (e.g. mark the closure or use the async overload with the sync `log` inside — `log` reads the `@TaskLocal` synchronously either way). Implementation detail, not a design gap.

3. **Task 7 regression example may need a compiling tweak.** "Declare `timeUnixNano` as `Int`" cascades into `LogRecord.init` call sites (`nowUnixNanoString()` returns `String`). A simpler throwaway regression that compiles cleanly: make `AnyValue.int` encode `try container.encode(v, ...)` (raw `Int64`, dropping `String(v)`) and assert `testJsonFieldShapes` goes red on the `count` attribute. Either works; just flag that the literal `Int` swap is not a one-line edit. This step is validation-only and reverted, so it does not affect deliverables.

4. **Fixture path walk-up depth.** From `#filePath` = `<root>/Tests/ObserveTests/ConformanceTests.swift`, reach the package root with three `deletingLastPathComponent()` calls before appending `contract/...`. The plan states the approach correctly; just get the count right at implementation time. No `Package.swift` resource bundle is needed — confirmed none is wired.

5. **`DictionaryCarrier` is public** — the plan's hedge ("if it is, use it; otherwise define a tiny test `Carrier`") can be resolved in favor of using `DictionaryCarrier` directly. No custom carrier needed.

## Positive Notes

- Correctly forbids `@testable import`, preserving the consumer-path guard that is the milestone's stated purpose (catching a future core+public split missing `@_exported import`).
- Decoded-structure (`NSDictionary`/`NSArray`) comparison instead of raw-byte equality correctly accounts for `JSONEncoder` not preserving object key order — the WATCH-POINT #1 corollary.
- Volatile-field normalization is scoped precisely to the three genuinely non-deterministic fields; trace ids are pinned rather than normalized, which keeps the golden comparison meaningful.
- The submodule-pin guard (Task 2) prevents silently validating against the wrong oracle — a real failure mode for fixture-based conformance suites.
- Task 7's deliberate-regression-then-revert proves the suite fails loudly, satisfying the roadmap's "a deliberate field-shape regression fails" done-when criterion without committing throwaway code.
- Commit plan is coherent and scoped (scaffolding+guard, then assertions; validation uncommitted).

PLAN_REVIEW_PASS
