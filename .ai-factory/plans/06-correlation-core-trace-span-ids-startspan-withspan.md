# Plan: Correlation core — trace/span ids + `withSpan`

## Context
Add the v0 correlation core in `Sources/Observe/Context/`: lowercase-hex trace/span id generation and `withSpan`, which mints a span context and binds it ambiently (via task 05's `runWithContext`) so logs emitted inside the scope inherit its `traceId`/`spanId`. **No span export, timing, status, or hierarchy** — today "a span is a context that stamps logs"; export arrives later with Tempo.

Builds directly on the task-05 ambient layer (present and reviewed):
- `TraceContext(traceId:spanId:traceFlags:)` — `internal Sendable, Equatable` value type.
- `getActiveContext() -> TraceContext?` and the async `runWithContext<T: Sendable>(_:_ body: @Sendable () async throws -> T) async rethrows -> T`.

## Settings
- Testing: yes (the DoD is behavioral — ids are valid lowercase hex of correct length and never all-zero; logs/active-context inside `withSpan` carry the span ids; nested spans restore the parent — and nothing else covers it)
- Logging: minimal
- Docs: no

## Key design decisions (read before implementing)

1. **`traceFlags` default for a root span = `1` (sampled).** The contract `contract/golden-record.json` pairs a trace/span id with `"flags": 1`, so a freshly minted root context must default `traceFlags = 1` to keep the task-10 conformance record matching. A nested `withSpan` **inherits the parent's `traceFlags`** unchanged (so an entire span tree carries `flags: 1`). There is no sampling logic in v0 — everything is recorded; the flag is a fixed convention, not a decision point.

2. **`withSpan` must carry `<T: Sendable>` and an `@Sendable` body.** The task-05 async `runWithContext` was implemented as `runWithContext<T: Sendable>(_:_ body: @Sendable () async throws -> T)`. `withSpan` delegates to it, so it must propagate the same constraints or it will not compile. (This is the over-constraint flagged in review 05; matching it is required here. If task 05's overload is later relaxed toward the stdlib shape, relax `withSpan` in lockstep.)

3. **Implement `withSpan` only; defer `startSpan`.** The spec note's signatures list only `withSpan`, and v0 has no span lifecycle (no begin/end, no timing/status). A manual `startSpan`/`end` pair does not map cleanly onto `@TaskLocal`'s strictly scope-based binding, and there is nothing to record at `end` yet. So the v0 correlation API is the scoped `withSpan`; `startSpan` is deferred until span lifecycle/export (Tempo). Flagged so the milestone's "startSpan/withSpan" vocabulary is consciously narrowed, not silently dropped.

4. **Id generation: `SystemRandomNumberGenerator` only, zero-padded lowercase hex, retry all-zero.** No Swift-Crypto, no Foundation, no third-party RNG (`UUID()` is for `service.instance.id` only — WATCH-POINT #2). Generate from `UInt64` words and format with a **zero-padding** hex routine. **Do NOT use `String(value, radix: 16)`** — it drops leading zeros, producing ids shorter than 16/32 chars (the classic bug this task must avoid). Lowercase is guaranteed by construction (hex alphabet `0123456789abcdef`). Reject all-zero ids (invalid per W3C) by regenerating.

5. **Everything stays `internal`, in `Context/`.** Correlation is part of the context layer; the public `withSpan` surface is exposed by task 08. No new dependencies; these files import nothing (stdlib `SystemRandomNumberGenerator`/`UInt64` only).

## Tasks

### Phase 1: Ids + span

- [x] **Task 1: Trace/span id generation**
  Files: `Sources/Observe/Context/TraceID.swift`
  - `func newTraceId() -> String` — 16 random bytes → **32** lowercase hex chars.
  - `func newSpanId() -> String` — 8 random bytes → **16** lowercase hex chars.
  - Implementation (recommended): draw `UInt64` words from a `SystemRandomNumberGenerator` (`var rng = SystemRandomNumberGenerator(); rng.next()`). `newSpanId` = one word; `newTraceId` = two words (hi, lo). Retry while the value is all-zero (`spanId`: word `== 0`; `traceId`: both words `== 0`).
  - Add an **internal** zero-padding formatter `func hex16(_ value: UInt64) -> String` that always returns exactly 16 lowercase hex chars (iterate 16 nibbles high→low into a `[UInt8]` over the `0123456789abcdef` alphabet, then `String(decoding:as: UTF8.self)`). `newTraceId` returns `hex16(hi) + hex16(lo)`. Keeping `hex16` internal lets a test pin zero-padding deterministically (decision #4). No `Foundation` import.

- [x] **Task 2: `withSpan`** (depends on Task 1)
  Files: `Sources/Observe/Context/Span.swift`
  `func withSpan<T: Sendable>(_ name: String? = nil, _ body: @Sendable () async throws -> T) async rethrows -> T` (internal). Body:
  - `let parent = getActiveContext()`
  - `let traceId = parent?.traceId ?? newTraceId()`
  - `let flags = parent?.traceFlags ?? 1` (decision #1)
  - `let ctx = TraceContext(traceId: traceId, spanId: newSpanId(), traceFlags: flags)` — always a fresh `spanId`.
  - `return try await runWithContext(ctx, body)` — binds `ctx` for the scope and restores the parent on exit (task 05).
  - `name` is accepted for API shape but **not yet recorded** (reserved for Tempo span export). Document this; do not bind it to a local (Swift does not warn on unused parameters). Doc comment must note the `Task.detached` carve-out inherited from task 05 (a detached task inside `body` sees `nil`).

### Phase 2: Tests

- [x] **Task 3: Correlation behavior tests** (depends on Task 2)
  Files: `Tests/ObserveTests/CorrelationTests.swift`
  Via `@testable import Observe`. Deterministic except for negligible-probability randomness assertions (uniqueness/all-zero).
  - **Id length:** `newTraceId().count == 32`, `newSpanId().count == 16` (assert over ~1000 iterations to also exercise the zero-padding path statistically).
  - **Lowercase hex only:** every char ∈ `0-9a-f`; assert the string equals its `.lowercased()` and matches `^[0-9a-f]{32}$` / `^[0-9a-f]{16}$` (use a small character-set check, not necessarily `NSRegularExpression`).
  - **Zero-padding (deterministic):** `hex16(1) == "0000000000000001"`, `hex16(0xff) == "00000000000000ff"`, `hex16(0) == "0000000000000000"` — directly pins the leading-zero bug (decision #4).
  - **Never all-zero:** across many iterations, neither id equals all-`0`s (32×`0` / 16×`0`).
  - **Uniqueness:** a few thousand `newTraceId()`/`newSpanId()` are collision-free (sanity on the RNG).
  - **Root span mints a trace:** outside any scope, `await withSpan { getActiveContext() }` yields a context with a valid 32-hex `traceId`, 16-hex `spanId`, and `traceFlags == 1`; after the call `getActiveContext() == nil`.
  - **Nested span inherits trace, forks span, inherits flags:** inside an outer `withSpan` capturing `outer`, an inner `withSpan` yields `inner` with `inner.traceId == outer.traceId`, `inner.spanId != outer.spanId`, `inner.traceFlags == outer.traceFlags`; after the inner scope, `getActiveContext() == outer` (parent restored).
  - **`Task.detached` carve-out inside a span:** inside `withSpan`, `await Task.detached { getActiveContext() }.value == nil` (re-confirms the task-05 carve-out at the span layer).
