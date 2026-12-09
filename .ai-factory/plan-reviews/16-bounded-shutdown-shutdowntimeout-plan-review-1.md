## Code Review Summary

**Files Reviewed:** 9 (the plan, the spec note `15-bounded-shutdown.md`, `ROADMAP.md`, `RULES.md`, `Batcher.swift`, `BatcherConfig.swift`, `URLSessionExporter.swift`, `Logging.swift`, `docs/broker-integration.md`, `Tests/ObserveTests/BatcherTests.swift`, `Package.swift`)
**Risk Level:** 🟡 Medium. The concurrency design is sound, but the plan leaves two comments and one doc sentence stating behaviour the change makes false.

### Context Gates
- **Roadmap:** OK. The plan maps to the open Follow-ups line "Bounded shutdown: `shutdownTimeout`", and its `Spec:` tag points to `.ai-factory/notes/15-bounded-shutdown.md`. Every bullet in the spec's "The change" section has a matching plan task:
  - the config field and its default;
  - the deadline-bounded wait;
  - cancel plus discard at the deadline;
  - a cancellation-aware loop;
  - a wait that does not depend on the export finishing;
  - updates to the doc comment and the broker guide.
  
  The "Out of scope" list (`flush()`, the request timeout, retry, persistence) is respected.
- **Rules (`RULES.md`):** OK. The plan adds no `print`/`os_log`, the public surface stays in the `Observe` namespace, and the export actor stays behind the `Exporter` protocol.
- **Architecture:** OK. No boundary change. `NSLock` is in Foundation on both Darwin and Linux corelibs. `Task.sleep(for:)` and `Duration` fit the `macOS 13 / iOS 16` floor and the Linux Swift 6.0 floor that task 14 set.

### Verified assumptions (correct)
- All 8 `BatcherConfig(...)` call sites (in `Runtime.swift`, `ConformanceTests`, `BatcherTests`, `LiveSmokeTests`, `PublicAPITests`) use the labelled `maxBatch:maxQueue:interval:` prefix or a subset of it. A defaulted trailing `shutdownTimeout:` therefore compiles at every site unchanged.
- `runDrain()` runs inside the `exportTask` itself (`Task { [weak self] in await self?.runDrain() }`), and `exporter.export(body)` is a direct await. So `task.cancel()` does reach `URLSession.data(for:)`, and the exporter's `catch` absorbs the cancellation error.
- The plan rejects `withTaskGroup`/`async let` over `task.value`, and the reason is correct. A structured group waits for all its children, and awaiting an unstructured `Task.value` ignores cancellation. Racing a watcher task against a sleeper task through a one-shot continuation is the right shape. The case where the finish arrives before the continuation is installed is covered explicitly, which matters on Swift 5.9: there, the body of `withCheckedContinuation` runs off the actor.
- The single-drain invariant holds. `scheduleDrain()` cannot start a second drain while a cancelled one that ignores cancellation is still running, because `exportTask` stays non-nil until that drain's own await-free exit.
- The `testShutdownDrainsInFlight` gate is released straight away, well inside the 3 s default, so the test stays green.

### Critical Issues
None.

### Issues

1. **A test comment goes stale and the plan does not update it.** In `Tests/ObserveTests/BatcherTests.swift`, `testShutdownDrainsInFlight` documents the mechanism this task replaces:
   - The inline comment before `await spy.releaseGate()` says: "Release the gate: the export completes, runDrain exits, exportTask → nil, then shutdown's `await exportTask?.value` unblocks."
   - The test's doc comment says: "`shutdown()` must wait for an already-started export to complete before returning."
   
   After this change, `shutdown()` no longer does `await exportTask?.value`. It races the drain against `shutdownTimeout`, and it waits for an in-flight export only within that deadline. The plan's Verify task says "Do not add new tests", which is fine, but it lists no files. So nothing in the plan updates these comments, and they will describe code that no longer exists. Add a comment-only edit to the plan:
   - The inline comment should say that the export completes, the drain exits, and the deadline-bounded wait in `shutdown()` resolves on the drain-finished side.
   - The doc comment should say that shutdown waits for an in-flight export that completes within `shutdownTimeout`.

2. **The broker guide's opening paragraph keeps an unbounded guarantee.** The plan says "Leave the snippet and the other paragraphs unchanged". However, the opening paragraph of "Flush on shutdown" ends with "…but the guarantee covers records already in the buffer, not in-flight hand-offs." Once the bound exists, buffered records are guaranteed only if the drain finishes within `shutdownTimeout`. Past the deadline they are abandoned. The plan's own Context section notes that this paragraph "state[s] no bound". The spec asks that the section state that shutdown "drains buffered records within `shutdownTimeout` and abandons the rest". Without a qualifier on this sentence, the section contradicts itself. Add a small edit to the plan, for example: "…the guarantee covers records already in the buffer that drain within `shutdownTimeout`, not in-flight hand-offs."

3. **Nit: the description of a second `shutdown()` call is slightly inaccurate.** The plan says: "Either the buffer is empty and `exportTask` is nil, so it returns at once". In fact the unchanged opening still calls `scheduleDrain()`. With `exportTask == nil`, that starts a new drain task that exits at once, and `guard let task = exportTask` then waits for that no-op task. The behaviour is fine: this is today's behaviour too, and it returns almost at once. Only the wording should be corrected so the implementer doesn't "fix" the opening to make the sentence literally true. The plan does say to keep the opening unchanged, and it should stay that way.

### Positive Notes
- The plan pins the anti-pattern (a structured group over `Task.value`) and gives the reason. That is exactly the trap this kind of task tends to fall into.
- It tells the implementer to cancel the sleeper after the race, so a fast healthy shutdown doesn't leave a 3-second timer behind. It also accepts, correctly, that a watcher task may outlive `shutdown()` when the exporter ignores cancellation.
- It updates the actor's type-level "Reentrancy invariant" paragraph and re-justifies the lost-wakeup argument for the cancelled exit path, rather than leaving that paragraph stale.
- The change to `BatcherConfig` keeps source compatibility (a defaulted trailing parameter) and goes through the existing `InitOptions.batch`, so `Runtime.swift` and `InitOptions.swift` need no change.

## Deferred observations
- Affects: `.ai-factory/ROADMAP.md` Follow-ups (a possible test task after "Bounded shutdown: `shutdownTimeout`") — The deadline path is the whole point of this task, and it fails silently: a regression just lets an unreachable backend hold the host's shutdown again, with no crash. Nothing in the existing suite exercises it, because every shutdown test uses an exporter that finishes inside the deadline. A regression to a structured wait, or to awaiting `exportTask?.value`, would stay green. This plan sets "Testing: no" and forbids new tests, so the gap can't be closed here without contradicting the plan. A follow-up test task would close it. It would use a `SpyExporter` whose gate is never released and which ignores cancellation, with a short `shutdownTimeout` (e.g. 100 ms). It would assert three things: `shutdown()` returns within the deadline plus slack, `bufferedCount()` is 0 afterwards, and a cooperative exporter observes cancellation.