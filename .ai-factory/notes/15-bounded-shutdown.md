# 15 — Bounded shutdown (`shutdownTimeout`)

**Task:** ROADMAP → Follow-ups → "Bounded shutdown: `shutdownTimeout`"
**Contract:** `observe-contract@v0.1.2` — no contract change; this makes the SDK's never-break-the-host guarantee hold on the shutdown path.
**Depth:** full — small change to the batcher, but it decides whether the host's graceful shutdown can be held by an unreachable backend.

## Problem

`Observe.shutdown()` (`Public/Logging.swift`) awaits `Batcher.shutdown()` (`Export/Batcher.swift`). The batcher sets `isShutdown`, cancels the timer, schedules a drain and awaits `exportTask`. The drain loop (`runDrain`) pops `maxBatch` records at a time and awaits `exporter.export(_:)` for each, until the buffer is empty. Nothing bounds the total: the only limit on one export is the exporter's own request timeout — the default `URLSessionExporter` (`Export/URLSessionExporter.swift`) sets `timeoutInterval` on its request, and a host-injected exporter has whatever limit it brings. The drain loop does not look at task cancellation, and `shutdown()` has no deadline of its own.

Against a backend that silently drops packets every export runs to its timeout, so a full buffer makes shutdown last as long as (buffer capacity ÷ batch size, rounded up) × the exporter timeout, where capacity is `BatcherConfig.maxQueue` and batch size is `BatcherConfig.maxBatch` (`Export/BatcherConfig.swift`). With the defaults that is on the order of a minute and a half. The tradeoxy broker's `LoggerShutdownHandler` awaits `Observe.shutdown()` during graceful shutdown, so the broker's own shutdown is held that long by an unreachable observability backend — a violation of the SDK's never-break-the-host guarantee.

## The change

- `BatcherConfig` gains `shutdownTimeout: Duration` with a short default of 3 seconds, set through the existing `InitOptions.batch`, in the style of `interval`.
- `Batcher.shutdown()` waits for the final drain for at most `shutdownTimeout`. A healthy drain that finishes inside the deadline returns as soon as it finishes, exactly as before.
- At the deadline the batcher cancels the in-flight export, discards the records still in the buffer, and `shutdown()` returns. The drain loop exits when its task is cancelled instead of exporting the next batch. `shutdown()` returns at the deadline even when an injected exporter ignores cancellation: the wait is not the export task's completion.
- `Observe.shutdown()` returns after the batcher does and still resets the SDK to its pre-init state; a second call stays a no-op.
- The doc comment of `Observe.shutdown()` and the "Flush on shutdown" section of `docs/broker-integration.md` state the bound in present tense: shutdown drains buffered records within `shutdownTimeout` and abandons the rest.

## Edge cases / watch

- The default `URLSessionExporter` request honours task cancellation; cancelling it ends the request and the exporter's silent-degradation path absorbs the error — nothing throws into `shutdown()`.
- Records enqueued after shutdown begins stay dropped, as today.
- The deadline bounds the whole drain, not each export; per-export timeouts are unchanged.

## Out of scope

`flush()` (no deadline added), the exporter's request timeout, retry, and persistence of abandoned records across restarts.

## After

`Observe.shutdown()` returns within `shutdownTimeout` plus scheduling latency whatever the backend does; with a reachable backend the buffer is drained and shutdown returns as soon as the last export completes; `shutdownTimeout` is configurable through `BatcherConfig`.
