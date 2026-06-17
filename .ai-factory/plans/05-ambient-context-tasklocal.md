# Plan: Ambient context — `@TaskLocal`

## Context
Add the ambient trace-context layer in `Sources/Observe/Context/`. It backs the active trace/span on `@TaskLocal` storage so `log` (task 08) can stamp `trace_id`/`span_id`/`flags` onto a record without any call site passing them, with **real propagation across `await`** in the structured task tree. This is the foundation that correlation (task 06, `startSpan`/`withSpan`) and propagation (task 07, `inject`/`extract`) build on — both produce/consume the `TraceContext` defined here.

Scope is exactly the context layer: the value type, the task-local storage, a reader, and the scope-binding helper. **Span/id minting and `withSpan` bodies are task 06; `inject`/`extract` are task 07 — out of scope here.**

## Settings
- Testing: yes (the milestone DoD is behavioral — visible across `await`, restored after scope, child-task inheritance, and the `Task.detached` non-inheritance carve-out — and nothing else covers it)
- Logging: minimal
- Docs: no

## Key design decisions (read before implementing)

1. **`@TaskLocal` gives real across-`await` propagation — but `Task.detached` does NOT inherit it (the Swift trap).** Task-local values are inherited by **child tasks** (`async let`, `TaskGroup`) and flow across `await` in the same structured task tree. A `Task.detached` starts with a **clean task-local slate** and sees `nil`. This is the load-bearing carve-out: it must be documented in code and explicitly tested. A host that needs context across a detached boundary must `extract`/re-bind explicitly (task 07). **Do NOT carry over the observe-js *browser* "sync + microtask" caveat** — that was a zone.js-avoidance limitation; `@TaskLocal` is genuine ambient context.

2. **No active context → `nil` is valid.** `getActiveContext()` returns `nil` at startup, in schedulers, or outside any `runWithContext` scope; `log` then emits a record with no trace ids. Not an error.

3. **`TraceContext` lives in `Context/` and is `internal`.** It is a small `Sendable` value type (`String`/`String`/`Int`) that depends on nothing in `Model/`, so it sits in the Context layer that owns it. (The architecture's `Context/ → Model/` edge is *allowed* but not *needed* here — `TraceContext` imports nothing.) All symbols stay `internal`: per the architecture, only `Public/` exposes API; tasks 06/07/08 consume these from within the same module. `@TaskLocal` requires the stored value be `Sendable`, which an `Optional<TraceContext>` satisfies.

4. **Provide both sync and async `runWithContext` overloads**, mirroring `TaskLocal.withValue`'s own two overloads. Task 06's `withSpan` needs the async form; the sync form is provided for completeness and sync call paths. Overload resolution picks by whether the passed `operation` closure is `async` — same mechanism `withValue` itself relies on.

## Tasks

### Phase 1: Context layer

- [x] **Task 1: `TraceContext` value type**
  Files: `Sources/Observe/Context/TraceContext.swift`
  `struct TraceContext: Sendable` (internal) with `let traceId: String`, `let spanId: String`, `let traceFlags: Int`, and a memberwise initializer (synthesized is fine since the type is `internal`). Add a short doc comment: this is the ambient trace context carried on `@TaskLocal`; `traceId`/`spanId` are lowercase hex (minted in task 06, parsed in task 07), `traceFlags` is the W3C trace-flags byte as an `Int`. Declare `: Sendable` explicitly (required to be a `@TaskLocal` value).

- [x] **Task 2: `Ambient` storage + `getActiveContext` + `runWithContext`** (depends on Task 1)
  Files: `Sources/Observe/Context/Ambient.swift`
  - `enum Ambient { @TaskLocal static var current: TraceContext? }` (internal namespace; `current` defaults to `nil`).
  - `func getActiveContext() -> TraceContext? { Ambient.current }` (internal) — the single read point `log` will call.
  - **Async overload:** `func runWithContext<T>(_ ctx: TraceContext, _ body: () async throws -> T) async rethrows -> T { try await Ambient.$current.withValue(ctx, operation: body) }`.
  - **Sync overload:** `func runWithContext<T>(_ ctx: TraceContext, _ body: () throws -> T) rethrows -> T { try Ambient.$current.withValue(ctx, operation: body) }`.
  - Doc comment on `runWithContext` must record the carve-out (decision #1): the context is visible across `await` and inherited by child tasks (`async let`/`TaskGroup`) for the dynamic scope of `body`, restored to the prior value when the scope exits, but **`Task.detached` inside the scope does NOT inherit it** (sees `nil`).
  - If the async overload surfaces a `sending`/Sendable-closure diagnostic under strict concurrency on the 5.9 toolchain, resolve it minimally (it mirrors `withValue`'s own signature, which compiles) — do not add new dependencies or change the public shape.

### Phase 2: Tests

- [x] **Task 3: Ambient-context behavior tests** (depends on Task 2)
  Files: `Tests/ObserveTests/AmbientContextTests.swift`
  Via `@testable import Observe`. Use a fixed sample `TraceContext` (e.g. `traceId: "0af7651916cd43dd8448eb211c80319c"`, `spanId: "b7ad6b7169203331"`, `traceFlags: 1`). These are deterministic — no timing reliance beyond trivial `await Task.yield()`/`Task.sleep` used only to force a suspension point.
  - **No context → nil:** outside any scope, `getActiveContext() == nil`.
  - **Visible synchronously:** inside `runWithContext(ctx)`, `getActiveContext()` equals `ctx` (compare fields; add `Equatable` to `TraceContext` *only if needed for assertions*, otherwise compare `traceId`/`spanId`/`traceFlags`).
  - **Visible across `await`:** inside the async `runWithContext` body, after an `await` (e.g. `await Task.yield()` or a tiny sleep), `getActiveContext()` still equals `ctx` — proves real across-`await` propagation.
  - **Restored after scope:** after `runWithContext` returns, `getActiveContext() == nil` (and, in a nested test, restored to the *outer* ctx — see below).
  - **Child task inherits (`async let`):** inside the scope, `async let v = getActiveContext(); await v` equals `ctx`.
  - **Child task inherits (`TaskGroup`):** inside the scope, a `withTaskGroup` child reads `ctx`.
  - **`Task.detached` does NOT inherit (the carve-out):** inside the scope, `await Task.detached { getActiveContext() }.value == nil`. This is the headline WATCH-POINT test.
  - **Nested scopes restore the parent:** `runWithContext(ctx1) { runWithContext(ctx2) { inner sees ctx2 }; after inner, sees ctx1 }`.
  - **Sync overload:** `runWithContext(ctx) { getActiveContext() }` (sync body) returns/sees `ctx` and restores `nil` after.
