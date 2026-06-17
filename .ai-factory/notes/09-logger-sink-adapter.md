# 09 — `Logger.append` sink adapter

**Task:** ROADMAP → Adapters → "`Logger.append` sink adapter"
**Contract:** `observe-contract@v0.1.2` (Recommended host → canonical mapping: loggers without levels default to `info`; never break the host; export off the caller's path; flush on shutdown)
**Depth:** full — Swift's analogue of observe-js's Winston transport; the only consumer-integration touch point.

## Goal

A thin adapter that wraps the broker's single logging sink — the custom `actor Logger`'s `append(svc:msg:)` — so its output is additionally shipped over OTLP **without touching the ~168 call sites**.

## Design (recommended signatures)

```swift
// inside the broker's Logger.append(svc:msg:) single sink — one added line:
Observe.log(.info, msg, attrs: ["svc": svc])
```

- The broker localizes output to `Logger.append(svc:msg:)` (in `Sources/App/Managers/Logger.swift`). The adapter is one added call in that single sink — **additive, no call-site changes**, exactly like swapping a Winston transport.
- **Level-less sink → `info`:** `append(svc:msg:)` carries no level, so default to `info` (per the contract host map). The `svc` argument becomes a record attribute, not a new label (attribute discipline).
- **Non-blocking hand-off:** the adapter calls `Observe.log`, which enqueues and returns promptly (task 04 `enqueue` is a non-blocking hand-off); it **never throws back into `append`** and never blocks the `actor Logger`.
- **Flush on shutdown:** wire `Observe.shutdown()` (task 04/08) into the broker's shutdown via a **`LoggerShutdownHandler`** so buffered records flush before exit. No file logging — records leave only over OTLP.

## Edge cases / watch

- `append` must stay fast and total: the SDK call is fire-and-forget into the batcher; any SDK fault degrades silently.
- The broker's own logger keeps doing whatever it already does (console/file is the host's concern); the adapter only *adds* the OTLP sink.
- Respect `actor Logger` isolation — the `Observe.log` entry is safe to call from within the actor (it hands off without awaiting export).

## Out of scope

Editing the broker beyond the single sink line + shutdown wiring (that integration lives in the broker repo). Span/propagation wiring at the broker's request boundaries (host integration, task 07 provides the primitives).

## Done when

Routing `Logger.append(svc:msg:)` output through the adapter ships records that pass conformance (task 10); no call sites change; a level-less message arrives as `info` with `svc` as an attribute; `LoggerShutdownHandler` flushes the buffer on shutdown.
