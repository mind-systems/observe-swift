# Code Review: 05 — Ambient context (`@TaskLocal`) (review 1)

**Plan:** `.ai-factory/plans/05-ambient-context-tasklocal.md`
**Files reviewed (in full):** `Sources/Observe/Context/TraceContext.swift`, `Sources/Observe/Context/Ambient.swift`, `Tests/ObserveTests/AmbientContextTests.swift`
**Risk Level:** 🟢 Low

## Verification performed

- `swift build --build-tests` (default concurrency) — clean, no warnings/errors.
- `swift build --build-tests -Xswiftc -strict-concurrency=complete` with all three files force-recompiled — clean, **no Sendable-capture warnings** (notably, the `@Sendable` async closures in the tests that capture `self` to read `self.ctx` do not warn).
- `swift test --filter AmbientContextTests` run **2×** — all **10** tests pass, deterministic.
- `swift test` (full suite) — **35/35 pass**, no regressions in the existing Model/Export tests.

## Correctness assessment — production code

- **`TraceContext`** is an `internal struct: Sendable, Equatable` with three `let`s and the synthesized memberwise init. `Equatable` is correctly included (the tests assert with `XCTAssertEqual`, so it is genuinely needed — matching the plan's "add only if needed"). `Sendable` is required for the `@TaskLocal` value and is present.
- **`Ambient.current`** is `@TaskLocal static var current: TraceContext?`, defaulting to `nil`. `getActiveContext()` reads it. Correct and minimal.
- **`runWithContext` (async + sync overloads)** both delegate to `Ambient.$current.withValue(_:operation:)`, which is exactly the right primitive for scope-bound, across-`await`, child-inheriting propagation with automatic restore. `@discardableResult` on both is a sensible touch (the sync path is used both for its return value and discarded).
- **Carve-out documented:** both the `Ambient` enum and `runWithContext` doc comments state the `Task.detached` non-inheritance rule, as required by the WATCH-POINT.
- **Architecture compliance:** everything is `internal` and lives in `Context/`; `TraceContext` depends on nothing (no `Model/` edge needed), matching the plan. No public symbols leak from a non-`Public/` folder.

## Correctness assessment — tests

The suite covers every DoD item and the empirical results confirm the semantics:
- no-context → `nil`; visible synchronously; visible across `await` (via `Task.yield()`); restored after both sync and async scopes; `async let` inheritance; `TaskGroup` inheritance; **`Task.detached` non-inheritance (the headline carve-out) → `nil`**; nested-scope parent restoration; sync-overload return-value forwarding.
- Tests are deterministic — the only suspension is a `Task.yield()` to force an `await` boundary; no wall-clock dependence. Confirmed stable across 2 runs.

## Observations (non-blocking)

### 1. (Advisory) The async overload is more constrained than the plan/stdlib — verify it doesn't over-constrain task 06's `withSpan`

The implemented async signature is:
```swift
func runWithContext<T: Sendable>(_ ctx: TraceContext, _ body: @Sendable () async throws -> T) async rethrows -> T
```
This adds `T: Sendable` **and** `@Sendable` to the `operation`, beyond both the plan's signature and `TaskLocal.withValue`'s own async overload (whose `operation` is **not** `@Sendable` and whose result is **not** `Sendable`-constrained). It compiles clean here (the plan's "resolve minimally if a diagnostic appears" was applied proactively), and is harmless for this slice.

The thing to watch: task 06's `startSpan`/`withSpan` is the host-facing wrapper around this function, so these constraints will propagate to user span bodies. A `@Sendable`-and-`Sendable`-returning requirement is usually fine (actors are `Sendable`), but a span body that returns a non-`Sendable` value or captures non-`Sendable` local state would be rejected at that layer. Recommend task 06 confirm its `withSpan` ergonomics against the broker's real call sites; if friction appears, relax this internal overload toward the stdlib shape (drop `@Sendable`/`T: Sendable`) — re-verify under `-strict-concurrency=complete`, which currently passes either way. No change required for this milestone.

## Verdict

The ambient-context layer is correct, minimal, and faithful to the spec: `@TaskLocal`-backed propagation across `await`, child-task inheritance, scope restoration, and the documented + tested `Task.detached` carve-out. Builds clean under complete strict-concurrency checking and all tests pass deterministically with no regressions. The single observation is a forward-looking advisory for task 06, not a defect in this slice.

REVIEW_PASS
