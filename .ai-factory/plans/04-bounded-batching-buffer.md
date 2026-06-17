# Plan: Bounded batching buffer

## Context
Add the actor-isolated buffer that sits between `log` and the `Exporter` (task 03). It accepts `LogRecord`s through a non-blocking `nonisolated enqueue`, holds them in a bounded in-memory queue (drop-oldest), flushes on size threshold and on a timed interval, wraps each drained batch into an OTLP `ExportLogsServiceRequest`, encodes it to JSON `Data`, and POSTs via the injected `Exporter`. `flush()` and `shutdown()` drain and await the in-flight export. The host never blocks or sees a throw on the `log` path; memory stays bounded when Loki is unreachable.

This depends on:
- `Exporter` (task 03, done): `func export(_ body: Data) async`, never throws.
- Model (task 02, done): `LogRecord`, `Resource`, `ResourceLogs`, `ScopeLogs`, `InstrumentationScope.default`, `ExportLogsServiceRequest` — all `internal`, all value types (implicitly `Sendable`).

Architecture allows `Export/ → Model/`, so the batcher uses the Model types directly (unlike task 03's opaque-`Data` seam).

## Settings
- Testing: yes (the milestone DoD is behavioral — drop-oldest, size flush, timed flush, shutdown drain — and nothing else in the roadmap covers it; conformance/live-smoke are tasks 10/11)
- Logging: minimal
- Docs: no

## Key design decisions (read before implementing)

1. **Actor reentrancy is the load-bearing correctness concern.** When `runDrain()` suspends at `await exporter.export(body)`, the `Batcher` actor is **free to process other calls** (enqueue, flush, timer-triggered drain). Two rules make this safe:
   - **Remove the batch from the buffer *before* awaiting the export** (pop into a local `let batch`, then `await`). A reentrant call then sees the shrunken buffer and cannot re-send the same records.
   - **Single in-flight export via a stored `exportTask: Task<Void, Never>?`.** `scheduleDrain()` starts the drain loop only if `exportTask == nil`; the loop drains until the buffer is empty, then nils `exportTask`. Because the buffer-empty check and the `exportTask = nil` assignment run in the same synchronous (await-free) region, no enqueue can interleave between them — so there is no lost-wakeup: a record enqueued before the region keeps the loop going, one enqueued after it starts a fresh task.

2. **Init takes the `Resource` — deliberate deviation from the note's `init(exporter:config:)`.** Encoding the OTLP envelope (`ExportLogsServiceRequest → ResourceLogs(resource:) → ScopeLogs(scope: .default) → logRecords`) requires the resource, and the note's flush step ("encode via the task-02 model") implies it. Holding the immutable `Resource` value (Sendable) is simpler than injecting an encode closure and keeps the allowed `Export/ → Model/` dependency. Signature: `init(exporter:resource:config:)`. Task 08 (public init) already builds the resource and can hand it in.

3. **Enqueue hand-off = spawn a `Task` into the actor.** `nonisolated func enqueue(_ record:)` does `Task { await self.append(record) }` and returns immediately — never blocks, never throws (no `throws` in signature). Cross-task ordering is **not guaranteed**: each `enqueue` fires an independent `Task`, so the order in which records land in the buffer (and therefore *which* records survive a drop-oldest trim) is nondeterministic. This is harmless in production: Loki orders by `timeUnixNano`, which each record already carries. It does, however, constrain the tests (see Task 3 — never assert *which* records survived on the fire-and-forget path).

4. **`Batcher` is `internal`, `BatcherConfig` is `public`.** The host tunes config through task 08's public init; it never touches `Batcher` directly.

5. **`flush()` is not a barrier against in-flight `enqueue` hand-offs.** `flush()` guarantees export of records **already appended to the buffer** at the moment it runs the drain. Because `enqueue` hands off through a detached `Task`, a `flush()` called immediately after a synchronous burst of `enqueue(...)` may run before some append Tasks have executed — those records are neither drained nor awaited. This is correct behavior, not a bug; tests must therefore assert counts by **bounded polling**, never by a bare `await flush()` immediately after enqueuing (see Task 3). Document this guarantee precisely on `flush()`.

## Tasks

### Phase 1: Config + actor

- [x] **Task 1: `BatcherConfig`**
  Files: `Sources/Observe/Export/BatcherConfig.swift`
  `public struct BatcherConfig: Sendable` with public `var maxBatch: Int`, `var maxQueue: Int`, `var interval: Duration`. Swift's *synthesized* memberwise init for a struct with public stored properties is **`internal`**, so write the public init **by hand** with defaults: `public init(maxBatch: Int = 100, maxQueue: Int = 2048, interval: Duration = .seconds(5))`. `Duration` is `Sendable` and available on the macOS 13 / iOS 16 deployment targets. Add a one-line doc comment per field (size-flush threshold / hard cap with drop-oldest / timed-flush interval).

- [x] **Task 2: `Batcher` actor** (depends on Task 1)
  Files: `Sources/Observe/Export/Batcher.swift`
  `actor Batcher` (internal). State: `private let exporter: Exporter`, `private let resource: Resource`, `private let config: BatcherConfig`, `private var buffer: [LogRecord] = []`, `private var exportTask: Task<Void, Never>?`, `private var timerTask: Task<Void, Never>?`, `private var isShutdown = false`, and a `private let encoder = JSONEncoder()`.
  - **`init(exporter:resource:config:)`** — store dependencies, then start the timer: `timerTask = Task { [weak self] in await self?.runTimer() }`.
  - **`nonisolated func enqueue(_ record: LogRecord)`** — `Task { await self.append(record) }`. Nothing else; never blocks or throws. (`LogRecord` is `Sendable`, so the capture is legal.)
  - **`private func append(_ record: LogRecord)`** — `guard !isShutdown else { return }`; append; enforce the cap with drop-oldest: `if buffer.count > config.maxQueue { buffer.removeFirst(buffer.count - config.maxQueue) }`; then `if buffer.count >= config.maxBatch { scheduleDrain() }`. (Cap is enforced *after* append so a single over-cap append still trims to exactly `maxQueue`.)
  - **`private func scheduleDrain()`** — `guard exportTask == nil else { return }`; `exportTask = Task { [weak self] in await self?.runDrain() }`.
  - **`private func runDrain() async`** — `while !buffer.isEmpty { let batch = Array(buffer.prefix(config.maxBatch)); buffer.removeFirst(batch.count); if let body = encode(batch) { await exporter.export(body) } }`; after the loop, `exportTask = nil`. (Batch is removed **before** the await — see decision #1. Encode failure drops that batch silently; it is already out of the buffer.)
  - **`private func encode(_ records: [LogRecord]) -> Data?`** — build `ExportLogsServiceRequest(resourceLogs: [ResourceLogs(resource: resource, scopeLogs: [ScopeLogs(scope: .default, logRecords: records)])])`; `return try? encoder.encode(envelope)` (nil on failure → caller drops; never throws).
  - **`private func runTimer() async`** — `while !Task.isCancelled { try? await Task.sleep(for: config.interval); if Task.isCancelled { break }; scheduleDrain() }`. (`Task.sleep(for: Duration)` is macOS 13+/iOS 16+; cancellation makes `sleep` throw, swallowed by `try?`, then the guard breaks.)
  - **`func flush() async`** — `scheduleDrain(); await exportTask?.value`. Starts (or joins) the single drain and awaits its completion, so all records **already in the buffer** are exported. No suspension between `scheduleDrain()` and reading `exportTask`, so the reference is stable. **Doc comment must state** that this drains records appended so far and is **not** a barrier against `enqueue` hand-off Tasks that have not yet run (decision #5).
  - **`func shutdown() async`** — `isShutdown = true` (enqueue/append now drop new records); `timerTask?.cancel(); timerTask = nil`; `scheduleDrain(); await exportTask?.value`. Cancels the timer and drains-and-awaits the final batch including any in-flight export. Idempotent: a second call finds an empty buffer and a nil timer.
  - **Doc comment on the actor** must restate (a) the reentrancy invariant (decision #1) so it is not refactored away, and (b) that `runTimer()` holds `self` strongly for the loop's lifetime — the `[weak self]` only guards entry, so the timer keeps the `Batcher` alive until `shutdown()` cancels it. This is intended for the process-lifetime singleton (teardown via task 09's shutdown handler), **not** a leak; do not "fix" it by removing the `[weak self]`.

### Phase 2: Tests

- [x] **Task 3: Behavioral unit tests** (depends on Task 2)
  Files: `Tests/ObserveTests/BatcherTests.swift`
  Add a deterministic spy exporter and tests via `@testable import Observe`. **Avoid real-time flakiness:** standardize every count-based assertion on a **bounded-poll helper** (poll `totalRecords` until it reaches the expected value or a deadline, e.g. ~2s, then assert) rather than a bare `await flush()` after a synchronous enqueue burst — per decision #5 the hand-off Tasks may not have run yet. Use a real (short) `interval` only for the timer test.
  - **Spy exporter:** `actor SpyExporter: Exporter` recording received bodies — `private(set) var bodies: [Data] = []`; `func export(_ body: Data) async { bodies.append(body) }`; plus an optional gate (an `await`ed continuation it holds until released) so a test can pin one export "in flight" to exercise reentrancy/shutdown. Expose `count` and `totalRecords` accessors (decode each body's `resourceLogs[0].scopeLogs[0].logRecords.count` and sum) for assertions. All accessors are actor-isolated → call sites `await` them.
  - **Deterministic-order test seam:** `private append` is unreachable even under `@testable`, and the `nonisolated enqueue` path is fire-and-forget (non-deterministic order, decision #3). Add a test-only `internal func enqueueForTest(_ record: LogRecord) async` on `Batcher` that **awaits** the append directly, so a test can build the buffer in a guaranteed order. Call sites `await` it.
  - **Test-only buffer accessor:** add an `internal func bufferedCount() -> Int { buffer.count }` on `Batcher`; it is actor-isolated, so test call sites `await batcher.bufferedCount()`.
  - **Size flush:** config `maxBatch: 10`, large `maxQueue`, long `interval`; `enqueue` 10 records; **poll** `totalRecords` until it reaches 10 (deadline) — proves the size trigger fires without waiting on the timer. Do not rely on a bare `await flush()`.
  - **Timed flush:** `maxBatch` high so size never triggers, `interval: .milliseconds(50)`; `enqueue` a few records; **poll** `totalRecords` up to a bounded deadline — proves the timer path fires independently of size.
  - **Drop-oldest bound (count only, fire-and-forget path):** `maxQueue: 5`, exporter gated so no drain completes; `enqueue` 20 records; **poll/await** until the actor has processed them, then assert `await batcher.bufferedCount() <= 5`. Do **not** assert *which* records survived here — append order is nondeterministic (decision #3).
  - **Drop-oldest keeps newest (deterministic path):** `maxQueue: 5`, exporter gated; use `enqueueForTest` to append 20 records **sequentially** with distinct sequence ids in the message body; assert `bufferedCount() == 5` **and** that the 5 retained are the newest (ids 16–20) — ordering is guaranteed only on this awaited seam.
  - **Shutdown drains in-flight:** `enqueue` records, `await shutdown()`, then **poll/assert** every non-dropped record reached the spy; assert a post-shutdown `enqueue` is dropped (spy `totalRecords` unchanged after a bounded wait); assert `shutdown()` is safe to call twice.
  - **Enqueue never blocks/throws:** call `enqueue` many times in a tight synchronous loop and assert it returns immediately (it is `nonisolated`/non-`throws` by signature; the test documents the contract and confirms records eventually arrive via a bounded poll, not a bare `flush()`).
