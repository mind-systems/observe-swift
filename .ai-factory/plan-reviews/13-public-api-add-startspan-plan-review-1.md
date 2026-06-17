# Plan Review: Public API — add `startSpan`

**Plan:** `.ai-factory/plans/13-public-api-add-startspan.md`
**Risk Level:** 🟢 Low
**Verdict:** Solid — verified against the live codebase. Minor, non-blocking suggestions only.

## Scope of verification

Cross-checked the plan against every file it touches and every assumption it makes:

- `Sources/Observe/Context/Span.swift` — confirmed it currently holds only `withSpanInternal(_:_:)` and **no** type named `Span` exists yet, so the new `public struct Span` introduces no name collision.
- `Sources/Observe/Context/TraceContext.swift` — confirmed it is `public struct ... Sendable, Equatable` with `public let` fields and **no explicit public init** (memberwise init is internal). The plan's instruction to "match that" for `Span` is accurate.
- `Sources/Observe/Public/Correlation.swift` — confirmed the existing `withSpan(_ name: String? = nil, _ body:)` and the `@discardableResult` style; the new `startSpan` / `withSpan(Span)` belong here.
- `Sources/Observe/Context/Ambient.swift` + `TraceID.swift` — confirmed `getActiveContext()`, `newTraceId()`, `newSpanId()`, `runWithContext` are all reachable from `Context/`, so the architecture dependency rule (Span/startSpanInternal stays within `Context/`) holds.
- `Sources/Observe/Context/Propagation.swift` — confirmed `injectInternal` emits `traceparent` from the active `traceId`/`spanId`, which is what makes the Task 3 round-trip assertion valid (see below).
- Test files `PublicSurfaceTests.swift` and `CorrelationTests.swift` — confirmed the `DictionaryCarrier` / `tearDown { await Observe.shutdown() }` patterns and the existing `withSpanInternal { getActiveContext() }` style the plan tells the implementer to follow.

## Context Gates

- **Architecture** (`.ai-factory/ARCHITECTURE.md` present): PASS. The plan keeps `Span` and `startSpanInternal` in `Context/` (depending only on `Context/` ids + ambient) and the public delegators in `Public/`, respecting the stated dependency direction. No boundary violation.
- **Contract**: PASS. Note 12 and the plan both state this is a no-contract-change task — the frozen contract already names `startSpan`; this only makes the Swift implementation match. `parentSpanId` lives solely on the new `Span` value and is intentionally dropped when binding the ambient `TraceContext`, so the OTLP wire shape and `TraceContext` are untouched. Consistent with the "frozen, cross-platform" rule in CLAUDE.md.
- **Roadmap**: PASS (informational). This implements the ROADMAP "Follow-ups → Public API: add `startSpan`" item; linkage is explicit in the Context section and note 12.

## Correctness checks

1. **Behavior preservation of `withSpanInternal`.** The refactor mints through `startSpanInternal(name)` then builds `TraceContext(traceId:spanId:traceFlags:)` from the span and binds via `runWithContext`. This is byte-for-byte equivalent to the current `let traceId = parent?.traceId ?? newTraceId(); let flags = parent?.traceFlags ?? 1; TraceContext(...)`. `CorrelationTests` (root / nested / detached) will stay green. ✓

2. **`withSpan(span)` binds the span's own `spanId`.** Task 1 specifies the new internal overload binds a `TraceContext` from the already-minted span (not a fresh `spanId`). This is what makes the Task 3 round-trip hold: `startSpan()` → `withSpan(span) { inject }` → `extract` yields `traceId`/`spanId` equal to the span's, because `injectInternal` writes the active context's `spanId` verbatim. The chain is internally consistent. ✓

3. **Overload resolution is unambiguous.** Existing call sites like `Observe.withSpan { ... }` (PublicSurfaceTests, PublicAPITests `testTraceStamping`) omit the first argument; only the `name: String? = nil` overload has a default, so they still resolve to it. The `withSpan(_ span: Span, ...)` overload requires an explicit `Span` first argument and cannot be reached by `nil` (Span is non-optional). No ambiguity, existing tests unaffected. ✓

4. **`Span` synthesis.** `public struct Span: Sendable, Equatable` with `let parentSpanId: String?` synthesizes `Equatable`/`Sendable` cleanly. No public init is required because the value is only ever produced by `startSpan()` — matches the `TraceContext` precedent. ✓

5. **File paths and API usage** are all correct as listed. No missing migrations (pure in-process data type, no persistence/wire change). No security surface touched.

## Suggestions (non-blocking)

- **Add `@discardableResult` to the new public `withSpan(_ span:)` overload** (and optionally the internal `withSpanInternal(_ span:)`), to match the existing `withSpan`/`withContext` overloads. Not strictly required for the Task 3 test (its body returns `Void`, which never warns on discard), but it keeps the public surface uniform and avoids a future warning when a caller scopes a non-`Void`-returning body.
- **Optional dedup:** `withSpanInternal(name)` could delegate to `withSpanInternal(span)` after minting via `startSpanInternal`, instead of inlining its own `TraceContext` construction. The plan's inlined approach is correct and has no recursion risk; this is purely a style/DRY nicety, not a defect.

## Positive notes

- The plan correctly identifies and preserves the module/namespace recursion guard (`withSpanInternal` naming, decision #8) rather than re-introducing the collision.
- Test coverage is well-targeted: Task 3 closes the exact note-13 blind spot via the consumer path (`import Observe`, no `@testable`), and Task 4 mirrors observe-js `span.node.test.ts` semantics through `@testable` — root/nested/distinct-roots. This matches the existing two-tier test split (PublicSurfaceTests for reachability, CorrelationTests for internals).
- "Data-only, no `end()`, nothing to leak" is the right call and explicitly neutralizes the earlier structured-concurrency hazard concern.

PLAN_REVIEW_PASS
