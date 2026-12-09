## Code Review Summary

**Files Reviewed:** 10. These are the plan; the spec `.ai-factory/notes/15-bounded-shutdown.md`; `ROADMAP.md`; `RULES.md`; `Package.swift`; and the sources and tests the plan touches: `Batcher.swift`, `BatcherConfig.swift`, `URLSessionExporter.swift`, `Logging.swift`, `Runtime.swift`, `InitOptions.swift`, `docs/broker-integration.md` and `Tests/ObserveTests/BatcherTests.swift`.
**Risk Level:** 🟢 Low

### Context Gates
- **Roadmap:** OK. The plan carries out the open Follow-ups line "Bounded shutdown: `shutdownTimeout`" and its `Spec:` note `15-bounded-shutdown.md`.
  - Every bullet in the spec's "The change" section has a matching task: the config knob, the deadline-bounded wait, cancel-and-discard, the unchanged `Observe.shutdown()` reset, and the two doc statements.
  - The spec's "Out of scope" items stay untouched: `flush()`, the exporter's request timeout, retry and persistence.
- **Rules (`RULES.md`):** OK.
  - No `print`/`os_log` is added.
  - The public surface stays in the single `Observe` namespace, with `BatcherConfig` set through the existing `InitOptions.batch`.
  - The exporter stays behind the `Exporter` protocol.
- **Architecture:** OK. No module boundary changes.
  - `Duration`, `Task.sleep(for:)` and `CheckedContinuation` all fit the `macOS 13 / iOS 16` floor (`swift-tools-version:5.9`).
  - `NSLock.withLock` is already used by `ObserveState` in `Runtime.swift`, which builds on both Apple platforms and Linux corelibs.

### Verified against the code
- **Existing call sites compile unchanged.** All `BatcherConfig(...)` call sites use a labelled prefix of `maxBatch:maxQueue:interval:`: `ConformanceTests`, six in `BatcherTests`, `LiveSmokeTests` and `PublicAPITests`. `Runtime.swift` builds its default with `BatcherConfig()`. A defaulted trailing `shutdownTimeout:` therefore compiles everywhere without edits.
- **Cancellation reaches the network request.**
  - `scheduleDrain()` creates `exportTask = Task { [weak self] in await self?.runDrain() }`, so `runDrain()` runs inside the task that `shutdown()` cancels.
  - `runDrain()` calls `exporter.export(body)` in that same task.
  - `task.cancel()` therefore cancels `session.data(for:)`, and `URLSessionExporter`'s bare `catch` swallows the cancellation error.
  - `Task.isCancelled` in the new loop condition sees the same task.
- **The deadline branch is safe.**
  - `task.cancel()` and `buffer.removeAll()` run in one isolated region after the continuation resumes.
  - When the cancelled drain wakes, it finds the buffer empty or itself cancelled, and nils `exportTask` in its await-free tail.
  - `append`'s `isShutdown` guard blocks new records, so the lost-wakeup reasoning still holds on the cancelled exit, as the plan's invariant rewrite says.
- **The plan rejects the right trap.** Waiting through `withTaskGroup`/`async let` over `task.value` would hang on an exporter that ignores cancellation. The plan's replacement meets the spec's "the wait is not the export task's completion": unstructured watcher and sleeper tasks feed a one-shot box guarded by `NSLock`, and the box handles a result that arrives before the continuation is installed.
- **The existing in-flight test stays green.** `testShutdownDrainsInFlight` releases its gate right after starting shutdown, well inside the 3 s default. The second `shutdown()` call in `testShutdownDrainsAndDropsPostShutdown` starts a no-op drain on an empty buffer, so it resolves almost at once.
- **The plan names every stale prose site.**
  - The three comments it quotes in `BatcherTests.swift` match the file word for word.
  - The opening paragraph, closing paragraph and `DispatchSemaphore` paragraph it quotes from the broker guide's "Flush on shutdown" section also match the file exactly.
  - The other mentions of shutdown, in `CLAUDE.md` ("flush any buffered records on shutdown") and in the ROADMAP's Definition of done, are generic and stay true.
- **The default has one home.** Only `BatcherConfig.init` and the new `shutdownTimeout` doc comment state the 3 s value. The other docs name the knob without its value.

### Critical Issues
None.

### Positive Notes
- The plan explains why a structured wait over `Task.value` hangs. It also accepts that a watcher task can outlive `shutdown()` when an exporter ignores cancellation, and explains why that is harmless.
- Cancelling the sleeper after the race means a fast, healthy shutdown leaves no pending 3-second timer behind.
- `shutdown()`'s opening is kept exactly as it is, including `scheduleDrain()`, with the reason stated. That stops the implementer from "simplifying" it in a way that would break repeat calls.
- The type-level "Reentrancy invariant" doc is rewritten for the new cancelled exit, and its reasoning is re-argued rather than left stale.
- The broker-guide sentence on the semaphore states a concrete bound, which is the question a broker operator actually has: the sync `shutdown` hook blocks for at most `shutdownTimeout` plus scheduling latency.

## Deferred observations
- Affects: `.ai-factory/ROADMAP.md` Follow-ups (a test task after "Bounded shutdown: `shutdownTimeout`")
  - **Gap:** the deadline path is the whole point of this task, and it can fail without anyone noticing.
    - Suppose it regresses to `await exportTask?.value` or to a structured group. An unreachable backend would then hold up the host's shutdown again.
    - Nothing would crash, and every existing shutdown test would still pass, because each one uses an exporter that finishes inside the deadline.
  - **Why deferred:** the plan sets "Testing: no", the spec does not ask for tests, and no follow-up test task exists in the roadmap.
  - **Suggested test:** a `SpyExporter` whose gate is never released and which ignores cancellation, plus a short `shutdownTimeout` (about 100 ms). It should assert:
    - `shutdown()` returns within the deadline plus some slack;
    - `bufferedCount()` is 0 afterwards;
    - a cooperative exporter sees `Task.isCancelled`.

PLAN_REVIEW_PASS