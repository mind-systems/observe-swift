# Plan: Bounded shutdown: `shutdownTimeout`

## Context
`Observe.shutdown()` must return within a configurable deadline whatever the backend does. A healthy drain still returns as soon as it finishes. At the deadline the batcher cancels the in-flight export and drops the records still buffered, so an unreachable backend can no longer hold up the host's graceful shutdown (spec: `.ai-factory/notes/15-bounded-shutdown.md`; no contract change, `observe-contract@v0.1.2` unchanged).

What the code shows now:
- `Sources/Observe/Export/Batcher.swift`
  - `shutdown()` sets `isShutdown`, cancels `timerTask`, calls `scheduleDrain()` and then runs `await exportTask?.value` with no deadline.
  - `runDrain()` loops `while !buffer.isEmpty`, pops up to `config.maxBatch` records into a local, and awaits `exporter.export(body)`. It never checks `Task.isCancelled`. It sets `exportTask = nil` at its end.
  - The actor's type-level doc comment says "the loop exits only after the buffer is empty". That sentence becomes false once cancellation is added.
- `Sources/Observe/Export/BatcherConfig.swift`
  - A public struct with `maxBatch` (100), `maxQueue` (2048) and `interval: Duration` (`.seconds(5)`). All three are defaulted init parameters.
  - Every existing call site uses the labelled `maxBatch:maxQueue:interval:` prefix or a subset of it: `Runtime.swift` (as `options.batch ?? BatcherConfig()`), `ConformanceTests`, `BatcherTests`, `LiveSmokeTests` and `PublicAPITests`.
  - No prose doc outside this file repeats a batcher default value.
- `Sources/Observe/Export/URLSessionExporter.swift`: `request.timeoutInterval = 5`. It uses `try await session.data(for:)` inside a `do/catch` that swallows every error, so a cancelled request ends silently.
- `Sources/Observe/Public/Logging.swift`: `Observe.shutdown()` awaits `batcher.shutdown()` and then calls `ObserveState.shared.clear()`. Its doc comment says only "Drains, shuts down the batcher, and resets…".
- `docs/broker-integration.md`, section "Flush on shutdown"
  - The opening paragraph ends "…but the guarantee covers records already in the buffer, not in-flight hand-offs."
  - The closing paragraph says "`Observe.shutdown()` drains already-buffered records, awaits the final export, and resets…".
  - Neither paragraph states a bound. The sync `shutdown` hook blocks on a `DispatchSemaphore` until `Observe.shutdown()` returns.
- `Tests/ObserveTests/BatcherTests.swift`, `testShutdownDrainsInFlight`
  - It holds one export with a gate and releases it right away. It must stay green: a drain that finishes inside the deadline still returns only after the export completes.
  - Its doc comment ("`shutdown()` must wait for an already-started export to complete before returning.") and its inline comment before `await spy.releaseGate()` ("…then shutdown's `await exportTask?.value` unblocks.") describe the unbounded wait this task replaces.

Assumptions:
- The default `shutdownTimeout` is `.seconds(3)`, per the spec. The value lives only in the `BatcherConfig.init` default and in the `shutdownTimeout` doc comment beside it. Other docs name the knob, not its value.
- Values of zero or below are not validated. They mean "abandon at once", and the spec asks for nothing more.
- `flush()`, the exporter's request timeout, retry and persistence stay unchanged, as the spec's "Out of scope" section requires.
- No new tests are added; the task does not ask for them.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Tasks

### Batcher deadline

- [ ] **Add `shutdownTimeout` to `BatcherConfig`**
  Files: `Sources/Observe/Export/BatcherConfig.swift`
  - Add `public var shutdownTimeout: Duration`. Give it a doc comment in the style of `interval`:
    - it is the upper bound on how long `shutdown()` waits for the final drain;
    - at the deadline the in-flight export is cancelled and the remaining buffered records are discarded;
    - the default is 3 seconds. This comment is the only prose that states the value.
  - Add an `init` parameter `shutdownTimeout: Duration = .seconds(3)` as the **last** parameter, after `interval`, and assign it. Existing `BatcherConfig(maxBatch:maxQueue:interval:)` call sites must compile unchanged.
  - Hosts set it through the existing `InitOptions.batch`. `InitOptions.swift` and `Runtime.swift` need no change.

- [ ] **Make the drain loop stop on cancellation** (depends on: Add `shutdownTimeout` to `BatcherConfig`)
  Files: `Sources/Observe/Export/Batcher.swift`
  - In `runDrain()`, change the loop condition to `while !buffer.isEmpty && !Task.isCancelled`. A cancelled drain then stops before exporting the next batch.
  - Keep `exportTask = nil` as the last statement, in the same await-free region, so the single-drain invariant holds on both exit paths.
  - Keep the rule that each batch is popped from the buffer before the `await`.

- [ ] **Bound `Batcher.shutdown()` by `config.shutdownTimeout`** (depends on: Make the drain loop stop on cancellation)
  Files: `Sources/Observe/Export/Batcher.swift`
  - **Opening.** Keep it exactly as it is: `isShutdown = true`, cancel and nil `timerTask`, `scheduleDrain()`. Do not reorder or remove `scheduleDrain()`.
  - **Wait.** Then `guard let task = exportTask else { return }` and wait for `task` with a deadline of `config.shutdownTimeout`.
  - **Drain finishes first.** Return at once. The healthy path is unchanged.
  - **Deadline wins.** Do these in one actor-isolated synchronous region, then return:
    1. `task.cancel()`. This cancels the in-flight `URLSessionExporter` request; the exporter's catch absorbs the error.
    2. `buffer.removeAll()`. This abandons the remaining records.
  - **The wait must not depend on the export task completing.** A host-injected exporter may ignore cancellation. Do not use `withTaskGroup` or `async let` over `task.value`: a structured group waits for every child before it returns, and awaiting an unstructured `Task.value` does not respond to cancellation, so the group would hang.
  - **Race the two outcomes through a one-shot continuation.** Add a small file-private `final class` guarded by `NSLock` that resumes a `CheckedContinuation<Bool, Never>` exactly once.
    - Take the lock only inside its synchronous methods, using `lock.withLock { … }` as `ObserveState` in `Public/Runtime.swift` does. This avoids the `noasync` diagnostics from calling `lock()` directly in async code.
    - Resume the continuation outside the locked region.
    - It must handle a finish that arrives before the continuation is installed: store the result and resume as soon as the continuation is installed.
    - Mark it `@unchecked Sendable` with a one-line justification comment, in the style of `ObserveState`.
  - **Two unstructured tasks.**
    - One awaits `task.value` and finishes with `true`.
    - One runs `try? await Task.sleep(for: timeout)` and finishes with `false`.
    - After the continuation returns, cancel the sleeper so a fast drain leaves no pending timer behind.
    - If the export ignores cancellation, the watcher task may outlive `shutdown()`; that is harmless.
  - **A second `shutdown()` call stays safe.**
    - If the previous drain has finished, `exportTask` is nil. The unchanged `scheduleDrain()` starts a fresh drain task that exits at once on the empty buffer, and the deadline-bounded wait resolves on the drain-finished side almost immediately. This is the same as today's behaviour.
    - If an earlier drain ignored cancellation and is still running, `exportTask` is still that task. The second call waits at most one more `shutdownTimeout` on it.
  - **Unchanged paths.** Records enqueued after shutdown starts are still dropped by `append`'s `isShutdown` guard. Do not touch `flush()`.
  - **Doc comments.**
    - `shutdown()`'s doc comment: it stops accepting records, cancels the timer and drains the buffer. It returns when the drain completes or when `config.shutdownTimeout` elapses, whichever comes first. At the deadline it cancels the in-flight export and discards the remaining records. It is safe to call more than once. Do not state the default value.
    - The actor's type-level "Reentrancy invariant" paragraph: the loop exits when the buffer is empty **or** its task is cancelled. Keep the lost-wakeup reasoning. It still holds because a cancelled exit also nils `exportTask` in the await-free region, and after shutdown no appends occur.

- [ ] **Align the in-flight shutdown test's comments** (depends on: Bound `Batcher.shutdown()` by `config.shutdownTimeout`)
  Files: `Tests/ObserveTests/BatcherTests.swift`
  - Edit comments only in `testShutdownDrainsInFlight`; leave the test code and its assertions unchanged.
  - Doc comment: replace "`shutdown()` must wait for an already-started export to complete before returning." with a statement that `shutdown()` waits for an already-started export that completes within `shutdownTimeout` before returning.
    - The rest of the doc comment ("Sequence: arm the gate → … → assert shutdown returned only after the export completed…") stays.
  - Inline comment before `await spy.releaseGate()`: replace "then shutdown's `await exportTask?.value` unblocks" with "then the deadline-bounded wait in `shutdown()` resolves on the drain-finished side". Keep the preceding "the export completes, runDrain exits, exportTask → nil".
  - Inline comment before `let shutdownTask = …` ("it must block on the in-flight export"): reword it to say it waits on the in-flight export, within `shutdownTimeout`.

### Public surface and docs

- [ ] **State the bound on `Observe.shutdown()`** (depends on: Bound `Batcher.shutdown()` by `config.shutdownTimeout`)
  Files: `Sources/Observe/Public/Logging.swift`
  - Leave the code unchanged: it awaits `batcher.shutdown()`, then `ObserveState.shared.clear()`, and a second call stays a no-op.
  - Rewrite the doc comment in present tense:
    - Shutdown drains buffered records to the exporter within `BatcherConfig.shutdownTimeout` (set through `InitOptions.batch`) and returns as soon as the drain completes.
    - If the deadline passes first, it cancels the in-flight export and abandons the remaining records, so an unreachable backend never holds up the host's shutdown.
    - It then resets the SDK to its pre-init state.
    - Keep the existing "safe to call multiple times / `Observe.start` may be called again" sentences.
  - Name the knob only. Do not repeat its default value.

- [ ] **State the bound in the broker guide** (depends on: State the bound on `Observe.shutdown()`)
  Files: `docs/broker-integration.md`
  - Edit only the "Flush on shutdown" section, in English and present tense, with no change-history wording. Name `shutdownTimeout` without stating its default value.
  - **Opening paragraph.** Qualify its final clause. Change "…but the guarantee covers records already in the buffer, not in-flight hand-offs." to "…but the guarantee covers records already in the buffer that drain within `shutdownTimeout`, not in-flight hand-offs."
  - **Closing paragraph.** In the paragraph that begins "`Observe.shutdown()` drains already-buffered records…", replace "awaits the final export" with the bound:
    - it drains buffered records within `shutdownTimeout`, configurable through `BatcherConfig` on `InitOptions.batch`;
    - it returns as soon as a healthy drain completes;
    - at the deadline it cancels the in-flight export and abandons the rest.
  - **Semaphore paragraph.** Add one sentence next to the `DispatchSemaphore` explanation: the sync `shutdown` hook therefore blocks Vapor's shutdown for at most `shutdownTimeout` plus scheduling latency.
  - Leave the snippet and the remaining text unchanged.

### Verify

- [ ] **Build and run the existing suite** (depends on: all above)
  Files: none (commands only)
  - Run `swift build` and `swift test` in the repo root.
  - All existing tests must pass, especially:
    - `BatcherTests.testShutdownDrainsInFlight`: the gate is released inside the deadline, so shutdown still returns only after the export lands;
    - the shutdown-idempotency and post-shutdown-drop assertions in `BatcherTests`.
  - `LiveSmokeTests` skips when Loki is down.
  - Do not add new tests.