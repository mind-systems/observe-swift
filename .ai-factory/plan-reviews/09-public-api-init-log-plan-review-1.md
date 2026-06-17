# Plan Review: 09 — Public API `init` + `log`

**Plan:** `.ai-factory/plans/09-public-api-init-log.md`
**Files reviewed against:** full `Sources/Observe/` tree, `Tests/ObserveTests/`, `contract/` fixtures, note 08, ARCHITECTURE.md, rules/base.md
**Risk Level:** 🟡 Medium — the plan is detailed, well-reasoned, and correctly grounded in the existing code; two concrete issues (one a genuine compile/recursion trap, one a test-flakiness hazard) need to be resolved before implementation, plus a couple of smaller clarifications.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. The plan keeps all public symbols in `Public/`, leaves `Model/ → nothing internal`, and respects `Context/ → Model/`. Promoting `Level` (in `Model/`) to `public` while keeping it physically in `Model/` is consistent with the dependency rules and the plan flags it as a deliberate exception. No boundary violations.
- **Rules (`.ai-factory/rules/base.md`):** PASS. `log` stays non-throwing/synchronous; export stays behind the actor/protocol; no `print`/`os_log`; `@TaskLocal` context untouched. Naming conventions are honored.
- **Roadmap:** WARN (informational). This implements the Core milestone "Public API: `init` + `log`". Decision #6 deliberately pulls `withSpan`/`inject`/`extract` public exposure into this task because no later task covers it — that linkage is sound and explicitly justified. No action required.
- **skill-context (`.ai-factory/skill-context/aif-review/SKILL.md`):** absent — no project-specific overrides to apply.

## Critical Issues

### 1. Module name == namespace name makes the public→internal delegation in Phase 3 recurse (or fail to compile)

The SwiftPM module is named `Observe` (`Package.swift` target `Observe`) **and** the public namespace is `public enum Observe`. Task 4 proposes:

```swift
public extension Observe {
    static func withSpan<T: Sendable>(...) async rethrows -> T { try await Observe_internalWithSpan(name, body) }
}
```

Two problems compound here:

- If the internal free functions keep their current names (`withSpan`, `inject`, `extract` in `Context/Span.swift` and `Context/Propagation.swift`), then inside `Observe.withSpan` the unqualified call `withSpan(name, body)` resolves to the **enclosing type's static member**, not the global function → infinite recursion. This compiles silently, so it will not be caught until runtime.
- The usual escape hatch — module-qualifying the global as `Observe.withSpan` — **does not work here**, because `Observe` names both the module and the enum, so `Observe.withSpan` resolves to the enum member, not the free function. There is no way to qualify your way out of the shadow when module name == type name.

The plan acknowledges "rename internal symbol or call directly" and the `Observe_internalWithSpan` naming implies a rename — but the consequence of that rename is not carried through. **This is the real fix: rename the internal free functions** (e.g. `withSpanInternal` / `injectInternal` / `extractInternal`, or a distinct prefix), and have the public wrappers delegate to those.

### 2. Missing migration: renaming the internal `withSpan`/`inject`/`extract` breaks existing tests

If issue #1 is fixed by renaming the internal symbols, the existing `@testable` tests that call them by their current names will no longer compile, and the plan's task list does not mention updating them:

- `Tests/ObserveTests/CorrelationTests.swift` — calls `withSpan { ... }` at lines 92, 105, 109, 139.
- `Tests/ObserveTests/PropagationTests.swift` — calls `inject(into:)` and `extract(from:)` at lines 17, 27, 35, 44, 54, 62/63, 85, 91, 99, 150.

`runWithContext` is **not** affected (the plan correctly keeps it internal and unrenamed; AmbientContextTests/PropagationTests keep working). Add an explicit task step: update the two test files to the renamed internal symbols (or have those tests exercise the new public `Observe.withSpan`/`inject`/`extract` surface instead). Either way it must be listed, or the build breaks.

> Note: this is the cleanest resolution, but if the reviewer/author prefer, Phase 3 is flagged as separable — deferring it to its own milestone sidesteps both #1 and #2 for this task. Given the milestone DoD requires the public correlation surface, resolving them here is preferable.

## Issues / Improvements

### 3. Double-init must not build an orphan `Batcher` (timer leak)

`Batcher.init` launches a process-lifetime timer `Task` (`Batcher.swift:42`). If `Observe.start` builds the batcher *before* checking idempotency and `install` then returns `false`, that second batcher's timer is never cancelled — a leaked, never-shutdown actor + timer.

The plan's `ObserveState.install(_ make: () -> Runtime) -> Bool` closure API is exactly the right shape to prevent this (construct lazily, inside the lock, only when `runtime == nil`). But the Task 2 prose reads eagerly: "Build `resource = …`; `exporter = …`; `batcher = …`; install the Runtime." Make the contract explicit: **the exporter/batcher/Runtime must be constructed inside the `make` closure**, so a losing second `start` never instantiates a batcher. Worth a one-line note in the task.

### 4. Test determinism: `enqueue` + single `flush()` is documented as racy

`Batcher.enqueue` is fire-and-forget — `Task { await self.append(record) }` (`Batcher.swift:59-61`) — and `Batcher.flush()` is explicitly documented as **not** a barrier against enqueue hand-off Tasks that haven't run yet (`Batcher.swift:64-70`). The public API can only use `enqueue` (the test-only `enqueueForTest` is not reachable from `Observe.start`/`log`).

Task 5's pattern is exactly the warned-against shape: `Observe.start(...)` → `await Observe.flush()` → assert `service.start` present; and `Observe.log(...)` → `await Observe.flush()` → assert record present. These can pass most runs and intermittently fail when the append Task hasn't executed before the drain. Recommend the tests **poll the spy until the expected record count appears (with a timeout)**, or flush in a short retry loop, rather than asserting after a single `flush()`. Call this out in Task 5 so the implementer doesn't write naive single-flush assertions.

### 5. Global state reset should be failure-safe

Task 5 resets via a trailing `await Observe.shutdown()` per test. Because `ObserveState.shared` is a process-global singleton and XCTest shares the process, a test that fails an assertion before reaching that line leaks initialized state into the next test. Use `tearDown`/`addTeardownBlock` (or `defer`) so shutdown runs even on assertion failure. Minor but prevents cross-test contamination that would look like a different bug.

### 6. `ObserveError.logBeforeInit` is dead per decision #4

Decision #4 states pre-init `log` drops silently with no `onError` notification (the callback lives in `InitOptions`, which doesn't exist yet at that point). So `ObserveError.logBeforeInit` is defined but never emitted. Either drop the case or add a comment marking it reserved, to avoid a reviewer later flagging unused API.

## Minor Notes

- **`TraceContext` public init:** Task 4 says promote "struct + members + memberwise init" to public. The synthesized memberwise init is `internal`; making it public requires a hand-written `public init`. In practice hosts obtain `TraceContext` from `extract` and never construct it, so `public let` properties may suffice — but if a public init is intended, it must be written by hand (note for the implementer).
- **`startSpan` not exposed:** the documented family API lists `startSpan`/`withSpan`, but `startSpan` is not implemented in any prior task (only `withSpan` exists in `Context/Span.swift`). The plan correctly exposes only what exists. No action — just confirming this is intentional and not an omission.
- **service.start severity literals:** decision #3 hard-codes `severityNumber 9` / `"INFO"`. Deriving from `Level.info.severityNumber` / `.severityText` would keep it single-sourced with the level table, but the literal is acceptable since the fixture pins it. Cosmetic.

## Positive Notes

- Strong grounding in the actual code: the `Level` access analysis, the `LogRecord.attributes(level:extra:)` level-first ordering, the `ExportLogsServiceRequest` decode path for the spy, and the fixture shape (eventName + dual `event.name` attribute, no trace fields) all match what's in the repo and the contract.
- Decision #2 (NSLock-guarded holder, copy the `Batcher` reference under the lock, call `nonisolated enqueue` outside it) correctly preserves the synchronous, non-throwing, non-blocking `log` contract while staying Linux/Vapor-portable — the rationale for avoiding an actor and `OSAllocatedUnfairLock` is exactly right.
- Decision #5's Bool-first type-switch to dodge `NSNumber`/`Int` bridging, plus dropping the reserved `level` key, is the correct conversion order and matches the SDK's attribute-discipline contract.
- The idempotency model (first-wins, `onError(.alreadyInitialized)`, exactly one `service.start`) and the shutdown-clears-state-for-reinit decision are both well-reasoned and testable.
- The plan honestly flags every deliberate access-level reversal (review-05's "TraceContext internal", review-06/07 deferred exposure) instead of silently changing them.

## Verdict

The plan is architecturally sound and unusually well-researched, but issues #1 and #2 (the `Observe` module/namespace name collision causing recursion, and the un-listed test migration that the required rename forces) would break the build/runtime if implemented as written, and #3/#4 are real correctness/flakiness hazards. Address these before implementation.
