# 04 — Bounded batching buffer

**Task:** ROADMAP → Core → "Bounded batching buffer"
**Contract:** `observe-contract@v0.1.2` (never break the host; bounded buffer, drop-oldest; honor actor isolation; flush on shutdown)
**Depth:** full.

## Goal

An actor-isolated buffer that flushes on size and interval, stays bounded under pressure, runs export off the caller's path, and flushes on shutdown — so `log` returns promptly and never blocks.

## Design (recommended signatures)

```swift
public struct BatcherConfig: Sendable {
  public var maxBatch: Int     // size-flush threshold, e.g. 100
  public var maxQueue: Int     // hard cap; drop-oldest beyond it, e.g. 2048
  public var interval: Duration // timed flush, e.g. .seconds(5)
}

actor Batcher {
  init(exporter: Exporter, config: BatcherConfig)
  nonisolated func enqueue(_ record: LogRecord)  // hand-off, never blocks/throws
  func flush() async
  func shutdown() async   // stop the timer, final drain
}
```

- **Enqueue is a non-blocking hand-off:** `nonisolated` entry that fires a `Task` into the actor (or appends to a `Sendable` mailbox); the host's `log` path never awaits export.
- **Queue:** capped at `maxQueue`; when full, **drop the oldest** (bounded in-memory, **no cross-restart persistence** in v0 — mirrors observe-dart).
- **Flush triggers:** buffer length ≥ `maxBatch`, or a timer tick (`Task` sleeping `interval`, re-armed). Single in-flight export — the actor naturally serializes.
- On flush: drain up to `maxBatch`, encode via the task-02 model, `await exporter.export(...)`. Failures are already silent (task 03).
- **`shutdown`:** cancel the timer task, final drain, await the in-flight export. Wired to the host's shutdown (task 09 `LoggerShutdownHandler`).

## Edge cases / watch

- Actor isolation honored (per the SDK contract): the buffer is actor state, `enqueue` hands off without blocking the caller.
- Bound + drop-oldest is the memory safety valve when Loki is unreachable; never an unbounded queue.
- A flush arriving mid-export must not double-send — actor serialization + a draining cursor handles this.

## Out of scope

The POST itself (task 03). Cross-restart persistence (deferred). Public `init`/`log` wiring (task 08). Shutdown-handler registration (task 09).

## Done when

The buffer caps at `maxQueue` and drops oldest; both timed and size flushes verified; `shutdown` drains and awaits the in-flight export; `enqueue` never blocks or throws.
