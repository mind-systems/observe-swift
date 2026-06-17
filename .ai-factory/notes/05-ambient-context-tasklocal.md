# 05 — Ambient context (`@TaskLocal`)

**Task:** ROADMAP → Core → "Ambient context — `@TaskLocal`"
**Contract:** `observe-contract@v0.1.2` (ambient context is platform-native; for Swift the mechanism is **`@TaskLocal`**; `trace_id` never threaded through call sites)
**Depth:** full — the context layer that correlation (task 06) and propagation (task 07) build on.

## Goal

A small ambient-context layer backed by `@TaskLocal`, so `log` reads the active trace/span without any call site passing it — with **real propagation across `await`**.

## Design (recommended signatures)

```swift
struct TraceContext: Sendable { let traceId: String; let spanId: String; let traceFlags: Int }

enum Ambient {
  @TaskLocal static var current: TraceContext?
}

func getActiveContext() -> TraceContext? { Ambient.current }

func runWithContext<T>(_ ctx: TraceContext, _ body: () async throws -> T) async rethrows -> T {
  try await Ambient.$current.withValue(ctx, operation: body)
}
```

- `@TaskLocal.withValue` binds the context for the dynamic scope of `body`, including work `await`-ed inside the same structured task tree — **real across-`await` propagation** (like Dart's `Zone`).
- Provide both sync and async `runWithContext` overloads as needed (`withValue` has both).

## Edge cases / watch

- **WATCH-POINT (the Swift trap):** `@TaskLocal` values are inherited by **child tasks** (`async let`, `TaskGroup`) but **NOT by `Task.detached`** — a detached task starts with a clean task-local slate and will see `nil`. Document this: spans do not cross a `Task.detached` boundary; if a host needs the context there, it must `extract`/re-bind explicitly. (This is the analogue of Dart's "fine across await" — same real propagation, with the detached-task carve-out.)
- Do NOT carry over the observe-js *browser* "sync + microtask" caveat — that was the zone.js-avoidance limitation; `@TaskLocal` is real ambient context.
- No active context → `getActiveContext()` is `nil` → logs carry no trace id (valid: startup, schedulers).

## Out of scope

Span/id generation and `startSpan`/`withSpan` bodies (task 06). `inject`/`extract` (task 07).

## Done when

A context set via `runWithContext` is visible to `getActiveContext()` **across `await` boundaries** in the same task tree, restored after the scope, read by `log`; a `Task.detached` inside the scope is documented (and tested) to NOT inherit it.
