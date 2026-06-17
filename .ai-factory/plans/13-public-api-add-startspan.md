# Plan: Public API: add `startSpan`

## Context
Add the contract-mandated `public func startSpan(...) -> Span` to observe-swift (it shipped only `withSpan`), restoring the family's uniform `startSpan`/`withSpan` vocabulary and closing the note-13-class blind spot by asserting reachability in `PublicSurfaceTests`. Pure data, no export — mirrors observe-js `src/core/span.ts`. No contract change.

## Settings
- Testing: yes (milestone explicitly requires `PublicSurfaceTests` coverage + green `swift test`)
- Logging: minimal
- Docs: no

## Tasks

### Phase 1: Span data type & minting

- [x] **Task 1: Add public `Span` value type and internal `startSpanInternal`, refactor `withSpanInternal` to mint through it**
  Files: `Sources/Observe/Context/Span.swift`
  Add a pure-data public struct to this file (it currently holds only `withSpanInternal`), mirroring observe-js `Span` and the existing `TraceContext` (which is `public ... Sendable, Equatable` with no public init — match that, no public init needed since `startSpan` returns the value):
  ```swift
  public struct Span: Sendable, Equatable {
      public let traceId: String
      public let spanId: String
      public let parentSpanId: String?
      public let traceFlags: Int
  }
  ```
  Add internal `func startSpanInternal(_ name: String? = nil) -> Span` mirroring observe-js `startSpan`: read `getActiveContext()`; if a context is active, inherit `traceId`, set `parentSpanId = active.spanId`, mint a fresh `spanId` via `newSpanId()`, inherit `traceFlags`; if none, mint a new root (`newTraceId()`, `parentSpanId: nil`, `traceFlags: 1`). `name` is reserved/unused in v0 — discard it explicitly (`_ = name`) and keep the existing reserved-`name` doc note. It is non-async (pure data, no `runWithContext`).
  Refactor the existing `withSpanInternal(_:_:)` to mint its context via `startSpanInternal(name)` instead of duplicating the inherit/id logic, then bind a `TraceContext(traceId:spanId:traceFlags:)` built from the span (dropping `parentSpanId`, exactly as observe-js `withSpan` binds `{traceId, spanId, traceFlags}`) through `runWithContext`. Behavior must stay identical so `CorrelationTests` (root/nested/detached) stay green.
  Add an internal overload `func withSpanInternal<T: Sendable>(_ span: Span, _ body: ...) async rethrows -> T` that binds a `TraceContext` from an already-minted `span` via `runWithContext` — this backs the public `withSpan(span)` path so `startSpan()` then `withSpan(span) {}` yields the same active context as `withSpan {}`.

### Phase 2: Public surface

- [x] **Task 2: Expose `startSpan` and a `withSpan(Span)` overload in the public API** (depends on Task 1)
  Files: `Sources/Observe/Public/Correlation.swift`
  In the `public extension Observe`, add `static func startSpan(_ name: String? = nil) -> Span { startSpanInternal(name) }` with a doc comment matching the existing `withSpan` style (inherit active trace or mint a new root; returns a pure-data value, no unmanaged resource / no `end()`, no export in v0; `name` reserved). Add an overload `static func withSpan<T: Sendable>(_ span: Span, _ body: @Sendable () async throws -> T) async rethrows -> T` delegating to `withSpanInternal(span, body)`, so a span from `startSpan()` can be scoped — mirroring observe-js `withSpan(spanOrName)`. Keep the existing string/`nil` `withSpan` overload unchanged.

### Phase 3: Tests

- [x] **Task 3: Add `startSpan` reachability + usability to `PublicSurfaceTests`** (depends on Task 2)
  Files: `Tests/ObserveTests/PublicSurfaceTests.swift`
  This is the blind-spot closer — the test uses the consumer path (`import Observe`, no `@testable`). Add a test that calls `Observe.startSpan()` at module scope and asserts the returned `Span` is well-formed: `traceId.count == 32`, `spanId.count == 16`, `traceFlags == 1`, and `parentSpanId == nil` for a root (called outside any active scope). Read the public fields to prove they are reachable. Add a round-trip test: `let span = Observe.startSpan()` then `await Observe.withSpan(span) { Observe.inject(into: &carrier) }`, extract, and assert the extracted `TraceContext.traceId`/`spanId` equal the span's — proving `startSpan` is usable with `withSpan`/`inject` through the public surface. Follow the existing `DictionaryCarrier`/`tearDown { await Observe.shutdown() }` patterns in this file.

- [x] **Task 4: Add internal `startSpan` semantics tests and run `swift test`** (depends on Task 3)
  Files: `Tests/ObserveTests/CorrelationTests.swift`
  Add `@testable` tests mirroring observe-js `test/span.node.test.ts` for the new minting logic: (a) root — `startSpanInternal()` outside any scope has `parentSpanId == nil`, fresh 32/16-char ids, `traceFlags == 1`; (b) nested — inside `withSpanInternal { ... }`, `startSpanInternal()` inherits the active `traceId`, sets `parentSpanId` to the active `spanId`, and mints a fresh `spanId`; (c) two root `startSpanInternal()` calls produce distinct `traceId`s. Follow the existing `withSpanInternal { getActiveContext() }` style. Then run `swift test` and confirm the whole suite is green.

## Notes / watch
- No contract change and no change to `TraceContext` or the OTLP wire shape — `parentSpanId` lives only on the new `Span` value and is intentionally dropped when binding the ambient `TraceContext` (matches observe-js).
- `Span` is data-only: no `end()`, no resource, no export — nothing to leak, no structured-concurrency hazard.
- Keep all new symbols' folder placement within the architecture's dependency rules: `Span`/`startSpanInternal` in `Context/` (uses `Context/` ids + ambient only), public delegators in `Public/`.
