# Code Review: 02 — Record model + level mapping + resource builder

**Plan:** `.ai-factory/plans/02-record-model-level-mapping-resource-builder.md`
**Scope:** typed OTLP/JSON model layer in `Sources/Observe/Model/` + unit tests. No transport/batching/`init`/`log` (tasks 03/04/08).
**Risk Level:** 🟢 Low — pure data layer, no I/O, no concurrency, no network.

## What was verified

- **`git diff HEAD` / `git status`:** five new model files (`Level`, `AnyValue`, `Resource`, `LogRecord`, `Envelope`), two new test files (`LevelTests`, `EncodingTests`), plus plan/review artifacts. No unexpected changes.
- **Read every changed source and test file in full.**
- **`swift build`** — `Build complete!`, no warnings.
- **`swift test`** — 18 tests, 0 failures (15 encoding/shape + 2 level + the pre-existing skeleton test).
- **Dependency hygiene:** `grep` confirms **no `public`** anywhere under `Sources/Observe/Model/` (all types `internal`), and the **only** import in the whole `Sources/Observe/` tree is `import Foundation` in `Resource.swift` (for `UUID`). Foundation-only, zero third-party deps — matches the architecture and WATCH-POINT #2.

## Contract conformance (cross-checked against `contract/` @ v0.1.2)

- **WATCH-POINT #1 (number-vs-string) — correct.** `timeUnixNano`/`observedTimeUnixNano` are `String`; `severityNumber`/`flags` are `Int`; `AnyValue.int` encodes via `String(v)` under `intValue`. Tests assert `String` vs `NSNumber` through `JSONSerialization` re-parse (never byte/key-order comparison) — the right technique. Verified live: `intValue` → `"42"`, time fields → JSON strings, severity/flags → JSON numbers.
- **`AnyValue` shapes** (`stringValue`/`intValue`/`boolValue`/`doubleValue`) and **`KeyValue` `{key,value}`** match the contract. Custom `Codable` is sound; round-trip test uses `Int64.max` (exact) and `0.0`/`1.5` (exact IEEE-754) — no precision flakiness, as advised in the plan.
- **Resource builder** emits exactly `project`, `service.name`, `service.instance.id` **in order**, instance id from `UUID().uuidString`, fresh per call (tested). `ResourceConfig` correctly surfaces `instanceId` for the later `service.start` marker.
- **Envelope tree** (`ExportLogsServiceRequest → resourceLogs → {resource, scopeLogs → {scope, logRecords}}`) uses synthesized camelCase `CodingKeys` matching the fixtures; `InstrumentationScope.default` is verbatim `{observe, 0.1.0}` (tested).
- **Optional omission** via synthesized `encodeIfPresent`: `nil` `traceId`/`spanId`/`flags`/`eventName` are absent; set values are present (both directions tested) — matches the golden record (has trace/span/flags, no `eventName`) and the `service.start` fixture (has `eventName`, no trace/span/flags).
- **Attribute order** `level`-first via `LogRecord.attributes(level:extra:)`, with `extra:` ready to carry `event.name` for task 08; order survives encode→re-parse (tested).

## Correctness / runtime analysis

- `Level.severity` force-unwraps are safe — the dictionary is exhaustive over the enum and `LevelTests` guards both per-case values and `allCases.count`, so an added case without a table entry fails loudly.
- The static `LogRecord.attributes(...)` and the instance `attributes` property share a base name but live in different namespaces (type vs instance) — compiles cleanly, confirmed by build. Cosmetic only.
- `KeyValue`'s two custom initializers do not suppress `Codable` synthesis (synthesis depends on property conformance, not on the presence of other inits) — confirmed by build/tests.
- No migrations, no shared mutable state, no async — none of the usual runtime hazards apply.

## Non-blocking observations (no action required)

- **`AnyValue` decode is strict by contract.** `init(from:)` reads `intValue` via `decodeIfPresent(String.self, …)`, so a *foreign* payload encoding `intValue` as a JSON number would throw a type mismatch rather than decode. This is **correct** for this SDK — the contract fixes `intValue` as a decimal string and the type only ever decodes its own output / contract fixtures. Noting only so it is a deliberate, understood boundary.
- **Instance-id casing** is uppercase (`UUID().uuidString`); the plan already flags this as acceptable (opaque UUID, case-insensitive check) with a `.lowercased()` escape hatch if task 10's golden diff ever pins lowercase. No change now.

## Conclusion

All plan done-conditions are met: every level mapped, resource shape correct, string/number encodings correct, attribute order `level`-first, scope verbatim, optionals omitted when nil — all covered by passing tests. Build clean, no warnings, no public leakage, Foundation-only. No bugs, security, or correctness issues found.

REVIEW_PASS
