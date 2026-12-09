## Code Review Summary

**Files Reviewed:** 5 source/doc files (`Batcher.swift`, `BatcherConfig.swift`, `Logging.swift`, `BatcherTests.swift`, `docs/broker-integration.md`). I also read the spec note `15-bounded-shutdown.md`, `URLSessionExporter.swift`, `Exporter.swift`, `Package.swift`, `RULES.md` and `ROADMAP.md` for context. The `.ai-factory/` plan and review artifacts in the commit are orchestrator bookkeeping and were not reviewed as code.
**Risk Level:** 🟢 Low

### Context Gates
- **Architecture:** OK. The change stays inside `Export/` and adds no new dependencies. The `Exporter` protocol is unchanged.
- **Rules:** OK. No `print` or `os_log` was added. The new helper is a file-private type next to the actor that uses it.
- **Roadmap:** OK. The change maps to the Follow-ups line "Bounded shutdown: `shutdownTimeout`" and its spec `.ai-factory/notes/15-bounded-shutdown.md`. The spec asks for six changes, and each one is implemented:
  - the config field with a 3-second default, set through `InitOptions.batch`;
  - a deadline-bounded wait;
  - at the deadline, cancel the export and discard the buffer;
  - a drain loop that stops when its task is cancelled;
  - a wait that does not depend on the export task finishing;
  - the bound stated in present tense in both the doc comment and the broker guide.
  
  Nothing in the "Out of scope" list was touched: `flush()`, the exporter timeout, retry and persistence are all unchanged.

### Verification performed
- `swift build -Xswiftc -strict-concurrency=complete` gives no diagnostics in the changed files.
- All 7 `BatcherTests` pass, including `testShutdownDrainsInFlight`.
- I ran three scratch tests in a separate detached worktree, which I then removed. They were not committed and the run's HEAD did not move. All three pass:
  - **Exporter that honours cancellation (10 records, `maxBatch: 1`, 300 ms timeout):**
    - `shutdown()` returns in under 1 s and the buffer ends at 0.
    - The in-flight export sees the cancellation, and only one export starts, so the cancelled loop exits before taking the next batch.
    - A second `shutdown()` returns at once.
  - **Exporter that ignores cancellation:** `shutdown()` still returns at the deadline. A second call is also bounded, and no further export starts.
  - **`shutdownTimeout: .zero`:** returns at once and the buffer ends at 0.

### Critical Issues
None.

### Correctness notes (no action needed)
- **Race helper (`ShutdownRace`):**
  - `install` runs before either competing task is created, so the "result arrives before install" branch never fires today. It is still a correct defensive path, as the plan asked.
  - `finish` is first-wins under the lock and resumes outside it, so the continuation resumes exactly once.
  - The sleeper's `try? await Task.sleep` falls through to `finish(false)` after it is cancelled, but by then a result is already stored, so the call is ignored. This is correct.
- **Drain loop:** the `exportTask = nil` assignment still sits in the await-free region after the loop, so both exit paths keep the single-drain invariant. Batches are still popped before the `await`.
- **Order at the deadline:** `task.cancel()` and `buffer.removeAll()` run synchronously on the actor. The drain is suspended inside `export` at that moment, so when it resumes it sees both a cancelled task and an empty buffer.
- **Public API:** `BatcherConfig.init` adds `shutdownTimeout` as the last defaulted parameter, so existing call sites compile unchanged.

### Positive Notes
- The wait correctly avoids `withTaskGroup` and `async let` over `task.value`. It races two unstructured tasks through a one-shot continuation, which is what keeps the bound when a host exporter ignores cancellation.
- The sleeper is cancelled once the race is decided, so a fast drain leaves no pending timer.
- `NSLock.withLock` matches the existing `ObserveState` pattern and avoids `noasync` diagnostics. The `@unchecked Sendable` justification follows the repository's style.
- The doc comments and the broker guide name the knob without repeating its default. The value lives only in `BatcherConfig`.
- The type-level reentrancy comment is updated to cover the cancelled exit, and it explains why no lost wakeup can follow it.

## Deferred observations
- Affects: `.ai-factory/notes/15-bounded-shutdown.md` — no committed test covers the deadline path: an export that hangs and either honours or ignores cancellation, with a check that `shutdown()` returns within `shutdownTimeout` and the buffer is discarded. The plan's settings explicitly ruled out new tests, so this is not a finding against this iteration. My scratch tests show the behaviour works, but a regression here would quietly bring back the unbounded shutdown hang that the task removes. It fits a follow-up test task: a hanging spy exporter with a short `shutdownTimeout`, asserting the elapsed-time bound and `bufferedCount() == 0`.

REVIEW_PASS