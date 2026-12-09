All the plan's tasks are done. `swift build` passes. `swift test` runs 83 tests with one failure, `LiveSmokeTests.testLiveSmokeToLoki`, which also fails with my changes stashed.

That test posts to a reachable local Loki and then can't find its record in Loki within 15 seconds. It doesn't call `shutdown`, so it doesn't exercise the new code. The plan expected it to skip when Loki is down, but Loki is up on this machine, so it ran and failed.

I didn't add a test for the deadline path. The existing `testShutdownDrainsInFlight` and the idempotency and post-shutdown-drop tests pass.

- **Config:** `BatcherConfig` now has `shutdownTimeout`, defaulting to 3 seconds, as the last init parameter. Existing call sites compile unchanged.
- **Drain loop:** `runDrain()` now also stops when its task is cancelled. It still sets `exportTask = nil` last, in the same await-free region on both exit paths.
- **Shutdown:** `Batcher.shutdown()` races the drain finishing against the deadline using a small private one-shot class, `ShutdownRace`. If the deadline wins, it cancels the export task and discards the remaining buffered records. A host exporter that ignores cancellation can't hold `shutdown()` past the deadline. The race also handles a result that arrives before the continuation is installed.
- **Docs and comments:**
  - The `shutdown()` and type-level doc comments in `Batcher.swift` describe the bound.
  - The `Observe.shutdown()` doc comment in `Logging.swift` does too.
  - `docs/broker-integration.md` covers the opening, semaphore and closing paragraphs of "Flush on shutdown". None of them states the default value.
  - I reworded the three comments in `testShutdownDrainsInFlight`, with no code changes.

No `DEVIATION` lines. The files matched the plan.