# Code Review: Public API: add `startSpan` (review 1)

Scope reviewed — the four code/test files in the staged diff:
- `Sources/Observe/Context/Span.swift` (new `Span` type, `startSpanInternal`, `withSpanInternal` refactor + `Span` overload)
- `Sources/Observe/Public/Correlation.swift` (`startSpan`, `withSpan(Span)` delegators)
- `Tests/ObserveTests/PublicSurfaceTests.swift` (consumer-path reachability)
- `Tests/ObserveTests/CorrelationTests.swift` (internal semantics)

Non-code artifacts (ROADMAP, notes, plan, plan-review JSON/MD) were not reviewed for correctness.

## Verification performed
- `swift build` — clean (no warnings).
- `swift test` — **83 tests, 0 failures**, including the 3 new internal `startSpanInternal` tests and the 3 new `PublicSurfaceTests` startSpan tests.
- Cross-checked against the reference implementation `observe-js/src/core/span.ts`.

## Correctness assessment

**Minting semantics match the contract / observe-js exactly.**
- Root (no active context): fresh `newTraceId()` + `newSpanId()`, `parentSpanId == nil`, `traceFlags == 1`. Mirrors observe-js `traceFlags: 0x01`, no `parentSpanId`.
- Nested (active context present): inherits `parent.traceId` and `parent.traceFlags`, `parentSpanId = parent.spanId`, fresh `spanId`. Mirrors observe-js.
- `withSpanInternal` now mints via `startSpanInternal` (no duplicated inherit/id logic) and binds a `TraceContext` built from the span, **dropping `parentSpanId`** — exactly as observe-js `withSpan` binds `{traceId, spanId, traceFlags}`. The pre-existing `CorrelationTests` (root/nested/detached) still pass, confirming behavior is unchanged.

**Overload resolution is unambiguous (the main risk with the added `Span` overloads).**
- `withSpan { }` / `withSpan("name") { }` bind to the `String? = nil` overload (the `Span` overload has no default and `Span` is not convertible from `String?`/`nil`).
- `withSpan(span) { }` binds to the `Span` overload only.
- Confirmed empirically: existing call sites (`Observe.withSpan { ... }`) and the new `withSpan(span)` sites all compile and pass.

**Concurrency / safety.** `Span` is `Sendable` (all stored members are `Sendable`), so capturing it into the `@Sendable` async body is sound. The value is pure data — no `end()`, no resource, nothing to leak; the structured-concurrency hazard the spec note warned about does not apply.

**Public reachability is genuinely proven.** `PublicSurfaceTests` uses `import Observe` without `@testable` and references `Span` and `Observe.startSpan()` directly; the suite compiling+passing closes the note-13 blind spot as intended.

**Architecture / dependency rules respected.** `Span` + `startSpanInternal` live in `Context/` and depend only on `Context/` ids (`newTraceId`/`newSpanId`) and the ambient slot; the public delegators live in `Public/`. `Span` being a public type inside `Context/` follows the existing `TraceContext` precedent. No change to `TraceContext` or the OTLP wire shape — no contract break.

## Minor observations (non-blocking, no action required)
- `startSpanInternal` uses `_ = name` to mark the reserved parameter as intentionally unused. Swift does not warn on unused function parameters, so the line is redundant; it is harmless and arguably documents intent. Not a defect.
- Doc comments are thorough and accurate; the root/nested/`name`-reserved descriptions match the implemented behavior.

No bugs, security issues, type mismatches, race conditions, or contract regressions found.

REVIEW_PASS
