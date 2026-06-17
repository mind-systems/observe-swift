# 10 — Contract conformance test (offline)

**Task:** ROADMAP → Verification → "Contract conformance test (offline — required)"
**Contract:** `observe-contract@v0.1.2` (golden fixtures = the oracle)
**Depth:** full for the decoded-comparison + number-encoding assertions; mechanical otherwise.

## Goal

Prove observe-swift serializes exactly what the frozen contract pins, with no live backend.

## Design

- **Import the SDK only through the public module — `import Observe` — never an internal target.** Single module makes note-13 structurally impossible, but the test still uses the **consumer path** so a future core+public split (without `@_exported import`) is caught here.
- Read fixtures from the submodule: `contract/golden-record.json`, `contract/fixtures/service-start.json`, `contract/levels.json`.
- Build the equivalent record(s) through the SDK (via `Observe`) with the fixtures' example values and **compare by decoded structure, NOT raw bytes** (WATCH-POINT #1 corollary): decode both the SDK output and the fixture with `JSONDecoder` (or to `[String: Any]`/`NSDictionary`) and assert deep equality. `JSONEncoder` does **not** preserve key order, so byte/string comparison would be falsely red.
- Assert the SDK's level table equals `contract/levels.json` (every token → `severityNumber`/`severityText`) — WATCH-POINT #3 enforcement.

## Edge cases / watch

- **WATCH-POINT #1 assertion:** assert the JSON *types* — `timeUnixNano`/`observedTimeUnixNano` and `AnyValue.intValue` are JSON **strings**; `severityNumber`/`flags` are JSON **numbers**. This is the diff that catches Swift's `JSONEncoder` encoding a numeric field as a number.
- Attribute **array** order must match (`level` first) — arrays preserve order even though object keys do not.
- Pin is `v0.1.2`; if the submodule is at another tag, fail loudly (assert `levels.json`'s `version` or the submodule ref).

## Out of scope

Any live network (task 11).

## Done when

The `swift test` conformance suite is green against `observe-contract@v0.1.2`, built on `import Observe`, comparing decoded structures; a deliberate field-shape regression (e.g. emitting `timeUnixNano` as a number) makes it fail.
