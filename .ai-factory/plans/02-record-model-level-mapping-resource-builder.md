# Plan: Record model + level mapping + resource builder

## Context
The typed model layer of the `Observe` SDK: `Codable` Swift structs in `Sources/Observe/Model/` that encode to the OTLP/JSON shape **exactly** as the frozen contract fixtures pin it (`contract/golden-record.json`, `contract/fixtures/service-start.json`, `contract/levels.json` at `v0.1.2`), the canonical `Level` → severity table, and the resource builder with the three frozen attributes.

All types in this milestone are **`internal`** (they live outside `Public/`). No public surface changes; no transport, batching, or `init`/`log` assembly (tasks 03/04/08). The single highest-risk concern is **number-vs-string encoding** — `JSONEncoder` emits by declared field type, and the contract requires some 64-bit fields as JSON *strings* and others as JSON *numbers*.

> **Note on `Level` visibility:** note 02's recommended signature shows `public enum Level`. This plan deliberately keeps it **`internal`** to satisfy the architecture constraint (only `Public/` exposes symbols). Follow the plan, not the note, on this point.

> **Test access:** every model type added here is `internal`, so the unit tests **must** use `@testable import Observe` (the existing `ObserveTests.swift` uses a plain `import Observe`, which cannot see internal symbols). Tasks 5 and 6 specify this; without it `swift test` fails to compile.

### Grounding facts (from `contract/` @ v0.1.2 — verified)
- Envelope: `resourceLogs[] → { resource{attributes[]}, scopeLogs[] → { scope, logRecords[] } }`, camelCase keys.
- `scope` is verbatim `{ "name": "observe", "version": "0.1.0" }`.
- Resource attributes, **in this order**: `project`, `service.name`, `service.instance.id` (the last is a fresh `UUID().uuidString`).
- `AnyValue` shapes: `{stringValue: String}`, `{intValue: String}` (**decimal string**), `{boolValue: Bool}`, `{doubleValue: Double}`. `KeyValue` is `{key, value}`.
- `LogRecord`: `timeUnixNano`/`observedTimeUnixNano` are **JSON strings**; `severityNumber`/`flags` are **JSON numbers**; `severityText` string; `body` is `{stringValue: msg}`; `attributes[]` with the `level` attribute **first**; `traceId`/`spanId` optional lowercase hex; `eventName` optional (set only for `service.start`).
- Optional record fields (`traceId`, `spanId`, `flags`, `eventName`) are **omitted entirely when absent** — the `service.start` fixture has no `traceId`/`spanId`/`flags` and adds `eventName`; the golden record has trace/span/flags and no `eventName`. Swift's synthesized `Codable` uses `encodeIfPresent` for optionals, which gives exactly this.
- Level table (per `levels.json`): trace→(1,`TRACE`), debug→(5,`DEBUG`), info→(9,`INFO`), warn→(13,`WARN`), error→(17,`ERROR`), fatal→(21,`FATAL`).
- **Field declaration order is irrelevant** — the fixtures differ in key order between themselves (`golden-record` has `body` before `attributes`; `service-start` has `eventName` before `body`), and comparison is by decoded structure, never byte/key order. Do not reorder struct fields chasing a fixture.

## Settings
- Testing: yes (the milestone done-condition is unit coverage)
- Logging: none (pure data layer)
- Docs: no

## Tasks

### Phase 1: Model types (`Sources/Observe/Model/`)

- [x] **Task 1: `Level` enum + severity table**
  Files: `Sources/Observe/Model/Level.swift`
  Add `enum Level: String, CaseIterable { case trace, debug, info, warn, error, fatal }` (raw values are the lowercase canonical tokens — these are the values used in the `level` attribute). All `internal`. Add the static table exactly as the note specifies:
  ```swift
  static let severity: [Level: (number: Int, text: String)] = [
    .trace: (1, "TRACE"), .debug: (5, "DEBUG"), .info: (9, "INFO"),
    .warn: (13, "WARN"), .error: (17, "ERROR"), .fatal: (21, "FATAL"),
  ]
  ```
  Expose computed accessors `var severityNumber: Int` and `var severityText: String` reading from the table (force-unwrap is safe — the dictionary is exhaustive over the enum; a `CaseIterable` test guards it, and `swift build` emits no warning for this). `severityNumber` is declared `Int` so it encodes as a JSON **number**. Do **not** read `levels.json` at runtime — the table is the typed source in code; the conformance test (task 10, later milestone) asserts equality with the file.

- [x] **Task 2: `AnyValue` + `KeyValue` with custom OTLP/JSON encoding** (depends on Task 1)
  Files: `Sources/Observe/Model/AnyValue.swift`
  Add `enum AnyValue: Codable, Equatable` with cases `.string(String)`, `.int(Int64)`, `.bool(Bool)`, `.double(Double)`. **Custom `Codable`** is required because each case is a single-key wrapper object and **`intValue` must encode as a decimal string** (WATCH-POINT #1):
  - `encode`: keyed container with keys `stringValue`/`intValue`/`boolValue`/`doubleValue`; for `.int(v)` encode `String(v)` under `intValue`; the others encode their native type.
  - `init(from:)`: probe the four keys in order, decoding `intValue` from a `String` via `Int64(_:)` (fail with `dataCorrupted` if non-numeric).
  Add `struct KeyValue: Codable, Equatable { let key: String; let value: AnyValue }` (synthesized `Codable` is correct: keys `key`, `value`). Both `internal`. Add a small convenience for the common case (`KeyValue(_ key:, string:)`) since nearly all attributes are string-valued — keep it minimal.

- [x] **Task 3: `Resource` + resource builder** (depends on Task 2)
  Files: `Sources/Observe/Model/Resource.swift`
  Add `struct Resource: Codable, Equatable { let attributes: [KeyValue] }`. Add a builder that produces the resource from `project` and `service` with the three attributes **in the exact contract order**: `project`, `service.name`, `service.instance.id`. Generate the instance id with **Foundation `UUID().uuidString`** (WATCH-POINT #2 — no Swift-Crypto, no third-party UUID). Surface the generated instance id to the caller (later milestones need it for the `service.start` marker / diagnostics) — e.g. a builder returning `(resource: Resource, instanceId: String)` or a tiny `ResourceConfig` struct holding `project`/`service`/`instanceId` with a `func resource() -> Resource`. Keep it `internal` and free of any `init`/`log` wiring (task 08). `import Foundation` for `UUID`.
  > Casing note: `UUID().uuidString` returns uppercase hex; the contract treats the instance id as an opaque UUID string, so this is fine for this milestone (Task 6 only checks `UUID(uuidString:) != nil`, which is case-insensitive). If a later golden diff (task 10) ever pins lowercase, add `.lowercased()` then — no action now.

- [x] **Task 4: `LogRecord` + scope/envelope tree** (depends on Task 2)
  Files: `Sources/Observe/Model/LogRecord.swift`, `Sources/Observe/Model/Envelope.swift`
  In `LogRecord.swift`, add `struct LogRecord: Codable, Equatable` with field **types chosen so `JSONEncoder` emits the contract shape** (WATCH-POINT #1):
  - `timeUnixNano: String`, `observedTimeUnixNano: String` — decimal strings, **never `UInt64`/`Int`**.
  - `severityNumber: Int`, `severityText: String`.
  - `body: AnyValue` (carries `{stringValue: msg}` as `.string(msg)`).
  - `attributes: [KeyValue]` — an **array** (order-preserving), `level` attribute first.
  - `traceId: String?`, `spanId: String?` — lowercase hex, optional.
  - `flags: Int?` — JSON number, optional.
  - `eventName: String?` — optional, set only for `service.start`.
  Rely on synthesized `Codable` (the property names already match the camelCase contract keys, so no custom `CodingKeys` needed; optionals omit-when-nil via synthesized `encodeIfPresent`). Add a small **attribute-assembly helper** that builds the `[KeyValue]` array with the canonical `level` attribute first followed by caller-supplied extras (e.g. `static func attributes(level: Level, extra: [KeyValue]) -> [KeyValue]`) — this is the model-layer guarantee the done-condition's "attribute order level-first" refers to; the full `log()`/`service.start` assembly stays in task 08. (The helper's `extra:` cleanly carries the `event.name` attribute for the `service.start` marker in task 08.)
  In `Envelope.swift`, add the wrapper tree, all `Codable, Equatable`, all property names matching the camelCase contract keys (synthesized `CodingKeys`):
  - `struct InstrumentationScope: Codable, Equatable { let name: String; let version: String }` with the canonical constant `{ name: "observe", version: "0.1.0" }` (verbatim per fixtures — expose as a `static let` default).
  - `struct ScopeLogs { let scope: InstrumentationScope; let logRecords: [LogRecord] }`
  - `struct ResourceLogs { let resource: Resource; let scopeLogs: [ScopeLogs] }`
  - `struct ExportLogsServiceRequest { let resourceLogs: [ResourceLogs] }`
  All `internal`.

### Phase 2: Unit tests

- [x] **Task 5: Level table tests** (depends on Task 1)
  Files: `Tests/ObserveTests/LevelTests.swift`
  Use **`@testable import Observe`** (the model types are `internal` — a plain `import Observe` cannot see them and the test would not compile). Assert every `Level` case maps to the expected `(severityNumber, severityText)` pair (drive off `Level.allCases` so a new case without a table entry fails loudly). Assert each raw value is the expected lowercase token (`info`, `warn`, …). These values mirror `levels.json` but are asserted against literals here; the file-equality check is the separate conformance test (task 10).

- [x] **Task 6: Encoding & shape tests** (depends on Task 2, Task 3, Task 4)
  Files: `Tests/ObserveTests/EncodingTests.swift`
  Use **`@testable import Observe`** (encodes/inspects `internal` model types — required to compile). Encode model values with `JSONEncoder` and **re-parse with `JSONSerialization`** to assert *JSON value types* (not raw bytes — `JSONEncoder` does not preserve object key order, so never byte-compare):
  - **WATCH-POINT #1, the core test:** in an encoded `LogRecord`, `timeUnixNano` and `observedTimeUnixNano` deserialize as Swift `String` (not `NSNumber`); `severityNumber` and `flags` deserialize as `NSNumber` (not `String`). Note: `JSONSerialization` bridges both JSON numbers *and* booleans to `NSNumber` on Apple platforms — the discriminator that matters here is **`String` vs `NSNumber`**; do not try to separate bool from int via the bridge.
  - **`AnyValue.int` is a string:** encoding `.int(42)` yields `{"intValue":"42"}` where `intValue` parses back as `String`; `.string`/`.bool`/`.double` use their native JSON types under the right wrapper key. Round-trip decode (`AnyValue` → JSON → `AnyValue`) is equal for each case — for `.double`, pick a value with an exact IEEE-754/JSON representation (e.g. `1.5` or `0.0`) so the encode→decode equality is not flaky.
  - **Attribute array order:** the helper from Task 4 puts `level` first; assert `attributes[0].key == "level"` and that order survives encode→`JSONSerialization` (parse the `attributes` array, check element 0's `key`).
  - **Resource shape:** the builder yields exactly three attributes in order `project`, `service.name`, `service.instance.id`; `service.instance.id`'s value is a valid `UUID` (`UUID(uuidString:) != nil`); two builds produce **different** instance ids (fresh per build).
  - **Scope verbatim:** the default `InstrumentationScope` encodes to `{name:"observe", version:"0.1.0"}`.
  - **Optional omission:** a `LogRecord` with `nil` `traceId`/`spanId`/`flags`/`eventName` produces JSON with those keys **absent**; a record with them set includes them.

### Phase 3: Verification

- [x] **Task 7: Build & test green** (depends on Task 5, Task 6)
  Files: (no source changes)
  Run `swift build` (no warnings) and `swift test` (all new tests pass; confirm the new test files compile with `@testable import Observe`). Confirm no type outside `Public/` is `public` (all Model types stay `internal`) and no third-party imports were added (Foundation only). This is a check task — no new model logic; defer exporter/batcher/assembly to tasks 03/04/08.

## Commit Plan
- **Commit 1** (after tasks 1-4): "Add OTLP record model, level table, and resource builder"
- **Commit 2** (after tasks 5-7): "Add unit tests for level mapping and OTLP/JSON encoding"
