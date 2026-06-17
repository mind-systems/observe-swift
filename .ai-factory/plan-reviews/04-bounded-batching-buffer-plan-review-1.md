# Plan Review: 04 — Bounded batching buffer

**Plan:** `.ai-factory/plans/04-bounded-batching-buffer.md`
**Files Reviewed:** plan + targeted codebase (`Export/Exporter.swift`, `Export/URLSessionExporter.swift`, `Model/Envelope.swift`, `Model/LogRecord.swift`, `Model/Resource.swift`, `Model/AnyValue.swift`, `Model/Level.swift`, `Public/Observe.swift`, `Package.swift`, tests, note 04, ROADMAP)
**Risk Level:** 🟡 Medium — the actor design is sound; the open issues are concentrated in the test plan's determinism.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. The batcher lives in `Export/` and depends only on `Model/` types (`LogRecord`, `Resource`, `ResourceLogs`, `ScopeLogs`, `InstrumentationScope.default`, `ExportLogsServiceRequest`) — exactly the one allowed cross-module edge (`Export/ → Model/`). `Batcher` stays `internal`, only `BatcherConfig` is `public`, honoring "nothing outside `Public/` exposes symbols" (the public config is a tuning struct, not API surface, and the host reaches it via task 08).
- **Rules (`.ai-factory/rules/base.md`):** PASS. Export failures stay silent (relies on task-03 `Exporter` which never throws); `enqueue` is non-blocking/non-throwing; actor isolation is honored; flush-on-shutdown is implemented; no `print`/`os_log`.
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS / linked. Maps to the `[ ] Bounded batching buffer` milestone (line 28) and its DoD (caps + drop-oldest, timed + size flush, shutdown drains in-flight, enqueue never blocks/throws). The plan's deviation from the roadmap/note signature `Batcher(exporter:config:)` to `init(exporter:resource:config:)` is explicitly justified (decision #2) and consistent with v0 "bounded in-memory drop-oldest, no cross-restart persistence" (line 12). No misalignment.

## API / Codebase Verification

All API assumptions check out against the current tree:
- `Exporter.export(_ body: Data) async` and `Sendable` — matches plan's usage and the single in-flight `await exporter.export(body)`.
- Envelope initializers are memberwise as the plan's `encode(_:)` calls them: `ExportLogsServiceRequest(resourceLogs:)`, `ResourceLogs(resource:scopeLogs:)`, `ScopeLogs(scope:logRecords:)`, `InstrumentationScope.default`. The encode expression in Task 2 compiles as written.
- `Resource`, `LogRecord` are internal value types with all-`Sendable` members → implicitly `Sendable`, so capturing `record` in `Task { await self.append(record) }` and holding `resource` in the actor are both legal.
- `Duration` / `Task.sleep(for:)` are available on the macOS 13 / iOS 16 deployment targets (`Package.swift`).
- File paths (`Sources/Observe/Export/BatcherConfig.swift`, `Batcher.swift`, `Tests/ObserveTests/BatcherTests.swift`) match the existing layout; `@testable import Observe` is the established test pattern (`EncodingTests.swift`).

The reentrancy argument in decision #1 is correct: popping the batch before `await`, plus the single-`exportTask` guard with the buffer-empty check and `exportTask = nil` in one await-free region, closes the lost-wakeup window. This is the load-bearing invariant and the plan rightly flags it.

## Findings

### Medium — drop-oldest test asserts an order the design does not guarantee
Task 3 "Drop-oldest bound" says to "assert that the retained records are the **newest** (encode distinct sequence ids ... assert the oldest were dropped)." But decision #3 states cross-task enqueue ordering is **not** guaranteed — each `enqueue` fires an independent `Task { await self.append(...) }`, so the actual append order (and therefore *which* 5 of 20 survive a `maxQueue: 5` trim) is nondeterministic. Asserting "sequence ids 16–20 survived" will be flaky.
- **Fix:** assert only the **count bound** (`bufferedCount() == 5` / `<= 5`) for the spawned-`enqueue` path. If you want to prove "oldest dropped" deterministically, drive `append` in a guaranteed order — e.g. add a test-only `internal func enqueueForTest(_:) async` that `await`s the append (private `append` is not reachable even under `@testable`), and append sequentially. Don't assert ordering on the fire-and-forget path.

### Medium — `flush()` does not cover records whose `enqueue` Task hasn't run yet; assert by polling, not a bare `await flush()`
`flush()` guarantees export of records **already appended to the buffer**. Because `enqueue` hands off via a detached `Task`, calling `flush()` immediately after a synchronous burst of `enqueue(...)` may run `scheduleDrain()` before some append Tasks have executed — those records are neither in the drained batch nor awaited, so the spy can legitimately show fewer than expected at assertion time. The "Size flush" test ("`await flush()` … total records == 10") is racy as literally written; the "(or poll)" hedge is the actually-correct path.
- **Fix:** standardize the count-based assertions on the bounded-poll helper (poll `totalRecords` until it reaches the expected value or a deadline), and state the precise `flush()` guarantee in the doc comment ("drains records appended so far"; it is not a barrier against in-flight `enqueue` hand-offs). This also matters for the "Enqueue never blocks/throws" and "Shutdown drains in-flight" tests, which already lean on "records eventually arrive."

### Low (WARN) — timer task retains `self`; a never-`shutdown()` Batcher won't deallocate
`timerTask = Task { [weak self] in await self?.runTimer() }` uses `[weak self]`, but the `[weak self]` only guards entry. Once `runTimer()` (an actor instance method) is executing its `while !Task.isCancelled` loop, `self` is held strongly for the loop's lifetime, so the timer keeps the `Batcher` alive until `shutdown()` cancels it. This is fine for the intended process-lifetime singleton (teardown is `shutdown()`, wired via task 09), but it means the buffer is not self-releasing. Worth one sentence in the actor doc comment so it isn't mistaken for a leak or "fixed" by removing the `[weak self]`.

### Low — `public` memberwise init must be written by hand
Task 1 says "a public memberwise `init` carrying defaults." Note that Swift's *synthesized* memberwise initializer for a struct with public stored properties is **`internal`**, not public. The plan's intent (defaults, public) requires an explicitly hand-written `public init(maxBatch: Int = 100, maxQueue: Int = 2048, interval: Duration = .seconds(5))`. Make this explicit in the task so it isn't assumed to be free.

### Nit — `bufferedCount()` is actor-isolated
The test-only accessor `internal func bufferedCount() -> Int` lives on the actor, so test call sites must `await batcher.bufferedCount()`. Harmless; just call it out so the test code reads correctly.

## Positive Notes

- The reentrancy/single-in-flight reasoning (decision #1) is precise and correct, and the plan explicitly asks for a doc comment to protect the invariant from being refactored away — good defensive design.
- The `init(exporter:resource:config:)` deviation is justified against the note rather than silently introduced, and keeps the dependency within the allowed `Export/ → Model/` edge instead of injecting an encode closure.
- Drop-oldest trim is correct: appending then trimming `if buffer.count > maxQueue { removeFirst(count - maxQueue) }` keeps exactly the newest `maxQueue` even for a single over-cap append.
- `shutdown()` idempotency and the "drop after shutdown" guard in `append` are both specified and tested.
- Encode-failure handling (batch already removed from buffer, `try?` → drop) correctly preserves the never-throw contract and avoids re-sending.

## Verdict

No critical or blocking architectural defects — the actor and flush/shutdown design is implementable as written and matches the contract. The two Medium findings are test-plan determinism issues that, left as-is, will likely produce flaky tests against a behavioral DoD. Address the drop-oldest ordering assertion and the poll-vs-`await flush()` race (and ideally the two Low notes) before implementing.
