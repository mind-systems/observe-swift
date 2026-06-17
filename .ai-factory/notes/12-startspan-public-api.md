# 12 — Add `startSpan` to the public API

**Task:** ROADMAP → Follow-ups → "Public API: add `startSpan`"
**Contract:** `observe-contract@v0.1.2` (Public API & semantics — `startSpan` / `withSpan`)
**Depth:** full — small change, but it closes a frozen-contract vocabulary gap and a note-13-class blind spot.

## Problem

The contract's public API names **`startSpan` and `withSpan`**, and the reference SDK observe-js implements both. observe-swift shipped only `withSpan` (`Public/Correlation.swift`); `grep startSpan Sources Tests` is empty, and `PublicSurfaceTests` does not reference it, so the omission passed silently — the blind spot note-13 warns about. This breaks the family's "uniform vocabulary on every platform" invariant (js ✓, dart ✗, swift ✗).

## The change

- Add `public func startSpan(_ name: String? = nil) -> Span` in `Public/Correlation.swift`, mirroring observe-js: if a context is active, inherit its `traceId` and set `parentSpanId` = the active `spanId`, mint a new `spanId`; if none is active, mint a new root trace (new `traceId`, no parent). `traceFlags` defaults to sampled. v0 is **pure data** — no export, timing, or status; `name` reserved/unused.
- It returns a `Span` **value** — no unmanaged resource, so none of the "manually-ended span" structured-concurrency hazard the review flagged; it is just data, usable with `withSpan(span) { … }` and `inject`. Have `withSpan` mint its span via `startSpan` (shared path; don't duplicate the inherit/id logic).
- It lives in `Public/`, so `import Observe` already exposes it — keep it there.
- **Add `startSpan` to `PublicSurfaceTests`** so the reachability guard (consumer-path `import Observe`) covers it, closing the blind spot.

## Edge cases / watch

- `startSpan()` then `withSpan(span) { }` must yield the same active context as `withSpan { }` minting internally — share the path.
- Returning a value (not an unmanaged resource) is the point — no `end()`, nothing to leak; keep it data-only (no export until Tempo).

## Out of scope

Span export, timing, status, hierarchy beyond `parentSpanId`. **No contract change** — the contract already specifies `startSpan`; this makes the implementation match it.

## Done when

`startSpan` exists in `Public/`, is reachable via `import Observe`, and is usable with `withSpan`/`inject`; `PublicSurfaceTests` asserts it; `swift test` stays green.
