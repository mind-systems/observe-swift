# Plan: Carrier-agnostic propagation (`inject`/`extract`)

## Context
Add W3C `traceparent` propagation in `Sources/Observe/Context/`, over an abstract string `Carrier` so core depends on **no transport library**. `inject` writes the active context's `traceparent` into a carrier; `extract` parses/validates a carrier's `traceparent` into a `TraceContext?` (the host then binds it ambiently via task-05 `runWithContext`). The broker is mid-chain: it `extract`s from the inbound webhook's HTTP `traceparent` header and `inject`s into outbound gRPC metadata — both are just `Carrier`s the host supplies. **No `grpc-swift`, no Vapor, no Foundation in core.**

Builds on existing in-module symbols (all `internal`):
- `TraceContext(traceId:spanId:traceFlags:)` — `Sendable, Equatable` value type (task 05).
- `getActiveContext() -> TraceContext?` and `runWithContext` (task 05).
- `hex16(_:) -> String` — zero-padded lowercase hex formatter (task 06), reused for the 2-hex flags.

## Settings
- Testing: yes (the DoD is behavioral — inject→extract round-trip over `DictionaryCarrier`, malformed `traceparent` → `nil` without throwing, and the same value serving two different carrier types — and nothing else covers it)
- Logging: minimal
- Docs: no

## Key design decisions (read before implementing)

1. **Keep this layer `internal`; defer public exposure to task 08.** The spec note writes `public func inject`/`extract` and `public protocol Carrier`, but the architecture mandates "only `Public/` exposes symbols," and a public `extract -> TraceContext?` would force `TraceContext` (and `runWithContext`) public mid-task. Consistent with task 06 (which kept `withSpan` internal and deferred public surfacing), implement `Carrier`/`DictionaryCarrier`/`inject`/`extract` **internal in `Context/`** now. Task 08 will lift the public surface (`init`/`log`, `withSpan`, `inject`/`extract`, `Carrier`/`DictionaryCarrier`, and the `TraceContext` they expose) into `Public/` coherently. This task's DoD is fully testable via `@testable import Observe`. **Flagged so the note's `public` is consciously narrowed, not silently dropped.**

2. **`split(separator: "-", omittingEmptySubsequences: false)` — mandatory.** Swift's default `split` **omits empty subsequences**, so `"00--<spanId>-01"` would wrongly parse to 3 parts and could pass an arity check. Pass `omittingEmptySubsequences: false` so empty fields are preserved and caught by the exact-arity (`== 4`) + per-field length checks. This is the single most error-prone line in the parser.

3. **Lowercase-hex-only validation (reject uppercase).** W3C `traceparent` is defined lowercase, and the contract convention is lowercase. `extract` validates each field against the `0123456789abcdef` alphabet only; an uppercase id is treated as malformed → `nil`. This round-trips our own lowercase `inject` output and keeps the parser strict. (Note: do **not** rely on `Int(_, radix: 16)` alone for hex validation — it accepts uppercase and a leading `+`/`-`; validate the alphabet first, then parse flags.)

4. **Accept only version `00`, exactly 4 fields.** `traceparent = version "-" traceId "-" spanId "-" flags`. Version `00` has exactly these 4 fields; reject any other arity or version. (Future W3C versions may append fields — out of scope; reject for now → `nil`.)

5. **Validation set per field:** `version == "00"`; `traceId` = 32 lowercase-hex **and not all-zero**; `spanId` = 16 lowercase-hex **and not all-zero**; `flags` = exactly 2 lowercase-hex. Any failure → `nil`, never throw.

6. **flags formatting on inject:** mask to a byte and emit 2 lowercase zero-padded hex chars. Reuse task-06 `hex16`: `String(hex16(UInt64(ctx.traceFlags & 0xff)).suffix(2))` — no new helper, no Foundation, guaranteed 2-char lowercase (e.g. flags `1 → "01"`, `0 → "00"`, `255 → "ff"`).

7. **Carrier shape:** `func get(_:) -> String?` + `mutating func set(_:_:)`; `inject(into: inout some Carrier)`, `extract(from: some Carrier) -> TraceContext?`. The `mutating`/`inout` shape suits value-type carriers (`DictionaryCarrier`); reference-type host carriers (a gRPC metadata object) conform with a non-mutating `set` and pass through `inout` fine. Core uses the lowercase key `"traceparent"` exclusively; case-insensitivity of real HTTP headers is the host adapter's concern.

## Tasks

### Phase 1: Carrier + propagation

- [x] **Task 1: `Carrier` protocol + `DictionaryCarrier`**
  Files: `Sources/Observe/Context/Carrier.swift`
  - `protocol Carrier { func get(_ key: String) -> String?; mutating func set(_ key: String, _ value: String) }` (internal).
  - `struct DictionaryCarrier: Carrier` (internal) wrapping `private(set) var storage: [String: String]`, with `init(_ dict: [String: String] = [:])`, `get` = `storage[key]`, `mutating set` = `storage[key] = value`. Expose `storage` read-only so tests can assert the written header. No imports.

- [x] **Task 2: `inject` + `extract`** (depends on Task 1)
  Files: `Sources/Observe/Context/Propagation.swift`
  - `func inject(into carrier: inout some Carrier)` — `guard let ctx = getActiveContext() else { return }` (no-op when no active context); build `"00-\(ctx.traceId)-\(ctx.spanId)-\(flagsHex)"` where `flagsHex = String(hex16(UInt64(ctx.traceFlags & 0xff)).suffix(2))` (decision #6); `carrier.set("traceparent", traceparent)`.
  - `func extract(from carrier: some Carrier) -> TraceContext?` — `guard let header = carrier.get("traceparent") else { return nil }`; `let parts = header.split(separator: "-", omittingEmptySubsequences: false)` (decision #2); `guard parts.count == 4 else { return nil }`; validate per decision #4/#5; on success `return TraceContext(traceId: String(parts[1]), spanId: String(parts[2]), traceFlags: flagsInt)` where `flagsInt = Int(parts[3], radix: 16)` (parsed only after the lowercase-hex check passes). Any validation failure returns `nil`; the function never throws.
  - Add a private `func isLowerHex(_ s: Substring, count: Int) -> Bool { s.count == count && s.allSatisfy { "0123456789abcdef".contains($0) } }` helper, plus all-zero rejection (`parts[1] != String(repeating: "0", count: 32)`, `parts[2] != String(repeating: "0", count: 16)`). No `Foundation` import.

### Phase 2: Tests

- [x] **Task 3: Propagation behavior tests** (depends on Task 2)
  Files: `Tests/ObserveTests/PropagationTests.swift`
  Via `@testable import Observe`. Use a fixed `TraceContext(traceId: "0af7651916cd43dd8448eb211c80319c", spanId: "b7ad6b7169203331", traceFlags: 1)`. All deterministic.
  - **Inject format (exact):** inside `runWithContext(ctx) { inject(into: &carrier) }` (sync overload), assert `carrier.storage["traceparent"] == "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"` — pins the `-`-joined shape and the 2-hex zero-padded flags (`1 → "01"`).
  - **Flags formatting:** repeat the inject-format check for `traceFlags: 0 → "...-00"` and `traceFlags: 255 → "...-ff"`.
  - **Inject is a no-op with no active context:** outside any scope, `inject(into: &emptyCarrier)`; assert `emptyCarrier.get("traceparent") == nil`.
  - **Round-trip:** inject (inside scope) then `extract(from: carrier)` (outside scope) yields a `TraceContext` equal to `ctx` (uses `Equatable`).
  - **Host binding pattern:** `let ext = extract(from: carrier)!; runWithContext(ext) { XCTAssertEqual(getActiveContext(), ext) }` — demonstrates the inbound bind the broker performs (extract does not bind itself).
  - **Same value serves a second carrier type:** define a minimal alternative carrier in the test (e.g. a `final class MetadataCarrier: Carrier` backed by `[String:String]`, simulating gRPC metadata) and round-trip the same `traceparent` through it — proves carrier-agnosticism (DoD).
  - **Malformed → `nil`, never throws** (table-driven; each `extract` returns `nil`): missing header; wrong arity (`"00-abc"`, and a 5-field string); bad version (`"01-…"`, `"ff-…"`); `traceId` length 31/33; `spanId` length 15/17; non-hex char (`g`); **uppercase** hex id (decision #3); empty field (`"00--<spanId>-01"`); all-zero `traceId` (32×`0`); all-zero `spanId` (16×`0`); bad flags (`"-1"` one char, `"-zz"` non-hex). Assert `nil` for every case and that no case throws.
