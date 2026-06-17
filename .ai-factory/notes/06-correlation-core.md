# 06 — Correlation core (trace/span ids + `startSpan`/`withSpan`)

**Task:** ROADMAP → Core → "Correlation core"
**Contract:** `observe-contract@v0.1.2` (Public API: `startSpan`/`withSpan`; spans stamp logs today, exported once Tempo is added)
**Depth:** full.

## Goal

Generate trace/span ids, hold the active span in the `@TaskLocal` context (task 05), and let logs inherit its ids — the v0 correlation core, **no span export/timing/status/hierarchy** beyond propagation.

## Design (recommended signatures)

```swift
func newTraceId() -> String  // 16 bytes → 32 lowercase hex chars
func newSpanId() -> String   // 8 bytes  → 16 lowercase hex chars

func withSpan<T>(_ name: String? = nil, _ body: () async throws -> T) async rethrows -> T
```

- **Id generation (WATCH-POINT #2):** draw bytes from **`SystemRandomNumberGenerator`** and hex-encode **lowercase**; **retry while all-zero** (invalid per W3C). **No Swift-Crypto**, no third-party RNG — `SystemRandomNumberGenerator` only. (`UUID()` is for `service.instance.id` only, task 02 — not for trace/span ids.)
- **`withSpan`:** mint a new `spanId`; inherit `traceId` from `getActiveContext()` if present, else mint a new one; build a `TraceContext`; run `body` inside `runWithContext(ctx, body)` (task 05) so the parent is restored on exit.
- **Log stamping:** `log` (task 08) reads `getActiveContext()` and stamps `traceId`/`spanId` when a context is active.

## Edge cases / watch

- `SystemRandomNumberGenerator` only; reject all-zero ids by regenerating.
- **lowercase** hex (the contract convention); do not emit uppercase.
- No span lifecycle/durations/status/tree export — today a span is "a context that stamps logs"; exporting arrives with Tempo.
- Nested `withSpan` restores the parent on exit (delegated to task 05's `@TaskLocal` scoping). Mind the `Task.detached` carve-out from task 05.

## Out of scope

Span export/timing/status (future, Tempo). Carrier `inject`/`extract` (task 07). The `log` body (task 08).

## Done when

Logs emitted inside `withSpan` carry the span's `traceId`/`spanId`; nested spans restore the parent on exit; generated ids are valid lowercase hex of the right length and never all-zero.
