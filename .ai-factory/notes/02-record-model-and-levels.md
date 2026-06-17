# 02 — Record model + level mapping + resource builder

**Task:** ROADMAP → Foundation → "Record model + level mapping + resource builder"
**Contract:** `observe-contract@v0.1.2` (Wire / OTLP-JSON encoding rules; Resource attributes; Level mapping; oracle = `golden-record.json` + `levels.json`)
**Depth:** full — the layer where Swift most easily breaks conformance (number encoding).

## Goal

The typed model layer: `Codable` structs that encode to OTLP/JSON exactly as the golden fixtures pin, the canonical level table, and the resource builder with the three frozen attributes.

## Design (recommended signatures)

```swift
public enum Level: String { case trace, debug, info, warn, error, fatal }

// WATCH-POINT #3 — typed static table; source of truth is the contract,
// enforced by the conformance test (task 10) asserting equality with contract/levels.json.
// Production path does NO file I/O.
static let severity: [Level: (number: Int, text: String)] = [
  .trace: (1, "TRACE"), .debug: (5, "DEBUG"), .info: (9, "INFO"),
  .warn: (13, "WARN"), .error: (17, "ERROR"), .fatal: (21, "FATAL"),
]
```

- **`LogRecord`** field types chosen so `JSONEncoder` emits the contract shape (WATCH-POINT #1):
  - `timeUnixNano: String`, `observedTimeUnixNano: String` — **decimal strings**, never `UInt64`.
  - `severityNumber: Int` — JSON **number**.
  - `severityText: String`.
  - `body` → `{ "stringValue": msg }`.
  - `attributes: [KeyValue]`.
  - `traceId: String?`, `spanId: String?` — lowercase hex.
  - `flags: Int?` — JSON **number**.
  - `eventName: String?` — set only for the `service.start` marker.
- **`AnyValue` encoding:** `{stringValue: String}`, `{intValue: String}` (**int value is a decimal string**, WATCH-POINT #1), `{boolValue: Bool}`, `{doubleValue: Double}`. A `KeyValue` is `{key, value}`.
- **`ExportLogsServiceRequest`** Codable tree: `resourceLogs[] → { resource{attributes}, scopeLogs[] → { scope: {name:"observe", version:"0.1.0"}, logRecords[] } }`, camelCase keys (`CodingKeys` matching `resourceLogs`/`scopeLogs`/`logRecords`).
- **Resource builder:** sets exactly `project`, `service.name`, `service.instance.id`. Instance id = **Foundation `UUID().uuidString`** (WATCH-POINT #2 — no Swift-Crypto, no third-party UUID).

## Edge cases / watch

- **WATCH-POINT #1 (the easiest Swift trip):** `JSONEncoder` encodes by the declared field type — a `UInt64`/`Int` becomes a JSON number, a `String` becomes a JSON string. The contract requires `timeUnixNano`/`observedTimeUnixNano` and `AnyValue.intValue` as **decimal strings**, while `severityNumber`/`flags` stay **numbers**. Declare timestamp/intValue fields as `String` from the start.
- **`JSONEncoder` does NOT preserve key order** — so the conformance test (task 10) must compare **decoded structures**, not raw bytes. Attribute *array* order (a real array, not a dict) is preserved and must match the fixtures: canonical `level` attribute **first**, then user/marker attributes.
- `scope` is `{name:"observe", version:"0.1.0"}` — verbatim per fixtures.

## Out of scope

POSTing (task 03), batching (task 04), `service.start` assembly + `init`/`log` (task 08).

## Done when

Unit tests cover every level → `(number, text)`; the resource carries exactly the three keys with a `UUID()` instance id; encoding emits timestamps/`intValue` as JSON strings and `severityNumber`/`flags` as JSON numbers; attribute array order is `level`-first. (Full golden diff in task 10.)
