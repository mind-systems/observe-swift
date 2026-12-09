Plan review is mostly done; I'm checking how far the "default 3 seconds" wording spreads before writing up the one finding.

## Code Review Summary

**Files Reviewed:** 10 (the plan, the spec `.ai-factory/notes/15-bounded-shutdown.md`, `ROADMAP.md`, `RULES.md`, `Batcher.swift`, `BatcherConfig.swift`, `URLSessionExporter.swift`, `Logging.swift`, `Runtime.swift`, `docs/broker-integration.md`, `Tests/ObserveTests/BatcherTests.swift`, `Package.swift`)
**Risk Level:** 🟢 Low. The concurrency design is sound and matches the code. One documentation problem remains: the plan copies a fact into places where it will drift.

### Context Gates
- **Roadmap:** OK. The plan matches the open Follow-ups line "Bounded shutdown: `shutdownTimeout`" and its `Spec:` note `15-bounded-shutdown.md`. Every bullet in the spec's "The change" section has a matching plan task. The "Out of scope" items stay untouched: `flush()`, the exporter's request timeout, retry and persistence.
- **Rules (`RULES.md`):** OK. The plan adds no `print`/`os_log`, keeps the public surface in the `Observe` namespace, and keeps the exporter behind the `Exporter` protocol.
- **Architecture:** OK. No boundary changes. `NSLock`, `Task.sleep(for:)` and `Duration` all fit the `macOS 13 / iOS 16` floor (`swift-tools-version:5.9`) and Linux corelibs.
- **Prior plan review (`…-plan-review-1.md`):** all three issues it raised are now covered by the plan:
  - The test comments in `testShutdownDrainsInFlight` are now edited by a dedicated task.
  - The broker guide's opening paragraph is now qualified.
  - The description of a second `shutdown()` call is now accurate: `scheduleDrain()` starts a no-op drain, and the bounded wait resolves on the finished side.

### Verified assumptions
- Every `BatcherConfig(...)` call site uses a labelled prefix of `maxBatch:maxQueue:interval:`:
  - `Runtime.swift`
  - `ConformanceTests`
  - `BatcherTests` (6 sites)
  - `LiveSmokeTests`
  - `PublicAPITests`

  A defaulted trailing `shutdownTimeout:` therefore compiles at every site unchanged.
- Cancelling the drain's export reaches the request:
  - `exportTask = Task { [weak self] in await self?.runDrain() }` runs `runDrain()` inside the task that gets cancelled.
  - `runDrain()` calls `exporter.export(body)` directly.
  - So `task.cancel()` reaches `session.data(for:)`, and `URLSessionExporter`'s `catch` swallows the cancellation error.
- The ordering at the deadline is safe. After `task.cancel()` and `buffer.removeAll()` run in one isolated region, the drain wakes from its export. It sees an empty buffer or `Task.isCancelled`, and nils `exportTask` in the await-free tail. The single-drain invariant holds.
- The plan rejects `withTaskGroup`/`async let` over `task.value`, and its reason is correct. It replaces them with a watcher/sleeper race through a one-shot locked box that also handles "finished before the continuation was installed". That is the shape the spec's requirement "the wait is not the export task's completion" needs.
- The box can follow `ObserveState`'s pattern: lock only inside synchronous methods (`lock.withLock { … }`). That avoids the `noasync` diagnostics `NSLock.lock()` raises when called directly in an async closure.
- `testShutdownDrainsInFlight` releases its gate immediately, well inside the 3 s default, so it stays green. The idempotent second `shutdown()` in `testShutdownDrainsAndDropsPostShutdown` also resolves at once.

### Critical Issues
None.

### Issues

1. **The default value is copied into two more places. Per the one-home rule, those should link to it.**
   - Two tasks write "default 3 seconds" into prose:
     - **State the bound on `Observe.shutdown()`** (doc comment in `Logging.swift`);
     - **State the bound in the broker guide** (`docs/broker-integration.md`, closing paragraph of "Flush on shutdown").
   - The default lives in exactly one place, the `BatcherConfig.init` parameter `shutdownTimeout: Duration = .seconds(3)`. Neither existing doc repeats any other batcher default: `interval`'s 5 s and `maxQueue`'s 2048 appear in no prose.
   - Failure scenario: a later task tunes the default to, say, `.seconds(5)` in `BatcherConfig.swift`. The `Observe.shutdown()` doc comment and the broker guide still say 3 seconds, nothing flags the mismatch, and a broker operator sizes their shutdown budget from the stale number.
   - Fix: in both places, name the knob without its value:
     - "within `BatcherConfig.shutdownTimeout` (set through `InitOptions.batch`)";
     - "within `shutdownTimeout`, configurable through `BatcherConfig` on `InitOptions.batch`".
   - If a reader-facing statement of the default is wanted, it has exactly one home: the new `shutdownTimeout` doc comment in `BatcherConfig.swift`, right next to the literal it describes.

### Positive Notes
- The plan states the trap (a structured wait over `Task.value`) and explains why it fails. This is the mistake this kind of task usually lands in.
- It cancels the sleeper after the race, so a fast healthy shutdown leaves no 3-second timer behind. It also correctly accepts that a watcher outlives `shutdown()` when the exporter ignores cancellation.
- It keeps `shutdown()`'s opening unchanged, including `scheduleDrain()`, and explains why. That stops the implementer from "simplifying" it.
- It rewrites the type-level "Reentrancy invariant" paragraph for the new cancelled exit, and re-argues the lost-wakeup reasoning for that path instead of leaving it stale.
- It keeps source compatibility: a defaulted trailing parameter, configured through the existing `InitOptions.batch`, so `Runtime.swift` and `InitOptions.swift` need no edits.

## Deferred observations
- Affects: `.ai-factory/ROADMAP.md` Follow-ups (a test task after "Bounded shutdown: `shutdownTimeout`") — The deadline path is the whole point of this task, and it fails silently. If it regresses to awaiting `exportTask?.value` or to a structured group, an unreachable backend holds the host's shutdown again. Nothing crashes, and every existing shutdown test still passes, because each one uses an exporter that finishes inside the deadline. This plan sets "Testing: no" and forbids new tests, so a follow-up test task should close the gap. Its setup is a `SpyExporter` whose gate is never released and which ignores cancellation, plus a short `shutdownTimeout` (~100 ms). It should assert three things:
  - `shutdown()` returns within the deadline plus slack;
  - `bufferedCount()` is 0 afterwards;
  - a cooperative exporter observes `Task.isCancelled`.