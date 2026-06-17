# Plan Review 2: 04 — Bounded batching buffer

**Plan:** `.ai-factory/plans/04-bounded-batching-buffer.md`
**Files Reviewed:** plan + targeted codebase (`Export/Exporter.swift`, `Export/URLSessionExporter.swift`, `Model/Envelope.swift`, `Model/LogRecord.swift`, `Model/Resource.swift`, `Model/AnyValue.swift`, `Public/Observe.swift`, `Package.swift`, `.ai-factory/ARCHITECTURE.md`, `.ai-factory/rules/base.md`, review-1)
**Risk Level:** 🟢 Low — the actor/flush/shutdown design is implementable as written, and every finding from review-1 has been folded into this revision.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. Batcher lives in `Export/` and depends only on `Model/` types (`LogRecord`, `Resource`, `ResourceLogs`, `ScopeLogs`, `InstrumentationScope.default`, `ExportLogsServiceRequest`) — the single allowed `Export/ → Model/` edge. `Batcher` stays `internal`; only `BatcherConfig` is `public`, consistent with "nothing outside `Public/` exposes symbols to callers" (the config is a tuning struct reached via task 08, not call-site API). Wire shape unchanged.
- **Rules (`.ai-factory/rules/base.md`):** PASS. Export failures silent (relies on task-03 `Exporter.export` which never throws — confirmed in `URLSessionExporter`); `enqueue` non-blocking/non-throwing; actor isolation honored; flush-on-shutdown specified; no `print`/`os_log`. Naming conventions (`PascalCase` types, `camelCase` members) respected.
- **Roadmap:** PASS / linked. Maps to the `Bounded batching buffer` milestone and its behavioral DoD (caps + drop-oldest, timed + size flush, shutdown drains in-flight, enqueue never blocks/throws). The `init(exporter:resource:config:)` deviation from the note's `init(exporter:config:)` is explicitly justified (decision #2) and stays within the allowed dependency edge.

## Verification of review-1 findings (all resolved)

- **Medium — drop-oldest ordering assertion on the fire-and-forget path:** RESOLVED. The plan now splits the test into a count-only assertion on the `enqueue` path (Task 3, "Drop-oldest bound (count only)") and a deterministic ordering assertion via a new `internal func enqueueForTest(_:) async` that awaits the append (Task 3, "Drop-oldest keeps newest"). Decision #3 documents the non-determinism that motivates the split.
- **Medium — `flush()` not a barrier against pending `enqueue` Tasks; assert by polling:** RESOLVED. Decision #5 states the precise `flush()` guarantee, Task 2 requires it on the doc comment, and Task 3 standardizes every count assertion on a bounded-poll helper instead of a bare `await flush()`.
- **Low (WARN) — timer task retains `self`:** RESOLVED. Decision #2 / Task 2's actor doc-comment requirement (b) now states the `[weak self]` guards only entry and the timer holds `self` strongly for the loop's lifetime by design, and warns against "fixing" it by removing the `[weak self]`.
- **Low — public memberwise init must be hand-written:** RESOLVED. Task 1 spells out the explicit `public init(maxBatch:maxQueue:interval:)` with defaults and notes that the synthesized memberwise init is `internal`.
- **Nit — `bufferedCount()` is actor-isolated:** RESOLVED. Task 3 states the accessor is actor-isolated and call sites `await` it.

## API / Codebase Verification

All assumptions check out against the current tree:

- `Exporter.export(_ body: Data) async` + `Sendable` — matches the single in-flight `await exporter.export(body)`.
- Envelope initializers are memberwise exactly as `encode(_:)` calls them: `ExportLogsServiceRequest(resourceLogs:)`, `ResourceLogs(resource:scopeLogs:)`, `ScopeLogs(scope:logRecords:)`, `InstrumentationScope.default`. The encode expression compiles as written.
- `Resource` and `LogRecord` are `internal` value types with all-`Sendable` members (`String`, `Int`, the `AnyValue` enum, `[KeyValue]`) → implicitly `Sendable`. Capturing `record` in `Task { await self.append(record) }` and holding `resource` in the actor are both legal.
- `Duration` and `Task.sleep(for:)` are available on the macOS 13 / iOS 16 targets declared in `Package.swift`.
- File paths (`Sources/Observe/Export/BatcherConfig.swift`, `Batcher.swift`, `Tests/ObserveTests/BatcherTests.swift`) match the layout; `@testable import Observe` is the established test pattern.

The reentrancy invariant (decision #1) is correct: popping the batch before the `await`, plus the single-`exportTask` guard with the buffer-empty check and `exportTask = nil` in one await-free region, closes the lost-wakeup window. The `flush()` reference-stability argument (no suspension between `scheduleDrain()` and reading `exportTask`) holds, and awaiting the captured task `.value` is unaffected by the drain later niling `self.exportTask`. `shutdown()` correctness (set `isShutdown`, cancel timer, drain-and-await, idempotent second call) is sound.

## Findings

### Nit — timer calls `scheduleDrain()` unconditionally, spawning a no-op drain Task each interval
`runTimer()` calls `scheduleDrain()` every `interval` regardless of buffer contents. When the buffer is empty, `scheduleDrain()` still creates `exportTask = Task { runDrain() }`, which immediately finds `buffer.isEmpty`, exits the loop, and nils itself — a transient no-op Task allocated on every tick for the process lifetime. Harmless and not blocking, but a one-line guard (`guard !buffer.isEmpty else { return }` inside the timer loop before `scheduleDrain()`, or at the top of `scheduleDrain()`) would avoid the churn. Leave the size/flush/shutdown call sites unchanged.

### Nit — pending `enqueue` Tasks are unbounded; only the buffer is capped
The `maxQueue` cap bounds `LogRecord`s **resident in `buffer`**, not the number of in-flight `Task { await self.append(record) }` hand-offs each holding one record. Under an extreme synchronous log burst, the actor's mailbox of pending `append` calls (each retaining a `LogRecord`) can briefly exceed `maxQueue` before they are processed. In practice this is bounded: `append` is non-suspending, so the actor drains its mailbox far faster than realistic log rates — even while a drain is suspended at `await exporter.export`, reentrancy lets queued appends run. The DoD's "memory stays bounded when Loki is unreachable" therefore holds (failed exports still return, the buffer trims). Worth at most a sentence in the design notes; not a defect to fix.

## Positive Notes

- The revision incorporates every review-1 finding precisely, including adding the `enqueueForTest` awaited seam and the bounded-poll discipline rather than papering over the non-determinism.
- The reentrancy / single-in-flight reasoning is rigorous and the plan mandates a protective doc comment so the invariant survives refactoring.
- Drop-oldest trim is correct: append-then-trim (`if buffer.count > maxQueue { removeFirst(count - maxQueue) }`) retains exactly the newest `maxQueue` even for a single over-cap append.
- Encode-failure handling (batch already removed, `try?` → drop) preserves the never-throw contract and avoids re-sending.
- `shutdown()` idempotency and the post-shutdown `enqueue`-drop guard are both specified and tested; the deviation `init(exporter:resource:config:)` is justified against the note and kept within the allowed dependency edge.

## Verdict

No critical, architectural, or blocking issues. All prior-review findings are resolved, every API and file-path assumption verifies against the codebase, and the concurrency reasoning is sound. The two remaining items are nits that do not need to gate implementation.

PLAN_REVIEW_PASS
