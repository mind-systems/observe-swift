# Broker integration

This guide covers the two source changes the tradeoxy broker makes to route its log output over OTLP, and how to drain already-buffered records before the process exits. Everything here is broker-side; the SDK requires no modification.

## Bootstrap

Call `Observe.start` once, before any logging flows — typically in the application entry point alongside other startup work:

```swift
Observe.start(InitOptions(
    project: "tradeoxy",
    service: "broker",
    endpoint: URL(string: "http://localhost:3100/otlp/v1/logs")!
))
```

The fields that matter for the broker:

- `project` and `service` become the `project` and `service.name` resource attributes stamped on every record. These are two of the three index labels (`project`, `service_name`, `level`); keep them stable across restarts.
- `endpoint` is the Loki OTLP ingest URL. On macOS the backend runs at `http://localhost:3100`; substitute the network address in other environments.
- `exporter` is optional. Omit it on macOS — the SDK uses `URLSessionExporter` by default. On Linux / Vapor, inject an `AsyncHTTPClient`-backed exporter when `URLSession` is unavailable.
- `onError` is an optional callback for non-fatal SDK events (duplicate init, reserved attribute key). Wire it to the broker's existing logger for visibility; omit to degrade silently.

A second call to `Observe.start` is a no-op — `onError` is notified with `alreadyInitialized` and the running SDK is unaffected.

## The single sink edit

The broker's `actor Logger` funnels all ~168 call sites through one function: `Logger.append(svc:msg:)`. Adding one line there is the only source change in the broker:

```swift
// Inside Logger.append(svc:msg:) — additive alongside existing output
Observe.log(.info, msg, attrs: ["svc": svc])
```

The existing console or file output is untouched; this line adds the OTLP sink alongside it. No other call sites change.

## Level mapping and attribute discipline

The broker's logger carries no severity level, so every record maps to `.info` — this is the correct cross-platform mapping when the source is level-less. The `svc` value is passed as a structured record attribute, not promoted to an index label. The label set stays at the agreed three fields (`project`, `service_name`, `level`), keeping index cardinality low regardless of how many services log through this sink.

## Why the call is safe from inside an actor

`Observe.log` enqueues the record and returns promptly in the same synchronous beat — it is not `async` and cannot `throw`. The hand-off to the export path is fire-and-forget: network I/O, retries, and buffer eviction run in a background task off the caller's path. If the OTLP endpoint is unreachable or slow, records buffer up to a configurable limit and excess records are dropped; nothing propagates back to `Logger.append`. The broker actor's own execution is unaffected regardless of backend state.

## Flush on shutdown

The SDK maintains an in-flight buffer. Without an explicit drain, records already buffered after the last timed flush are lost when the process exits. Note that records enqueued in the same instant as shutdown may not yet have been appended when the drain runs — this is not a real-world concern during a graceful shutdown (which runs after the last request completes), but the guarantee covers records already in the buffer, not in-flight hand-offs.

The snippet below is a Vapor `LifecycleHandler` that calls `Observe.shutdown()` during graceful shutdown. It is **broker-side code** — it depends on Vapor and is not part of the zero-dependency SDK; copy it into the broker repo:

```swift
// Broker-side — depends on Vapor, not part of the SDK
struct LoggerShutdownHandler: LifecycleHandler {
    func shutdownAsync(_ app: Application) async {
        await Observe.shutdown()
    }

    func shutdown(_ app: Application) {
        let sema = DispatchSemaphore(value: 0)
        Task { await Observe.shutdown(); sema.signal() }
        sema.wait()
    }
}
```

Which hook Vapor invokes depends on the shutdown path the broker uses: `shutdownAsync` fires when the app exits through an async entrypoint (e.g. `try await app.execute()`); the sync `shutdown` fires when it exits through `app.shutdown()`. Vapor's default implementation of `shutdownAsync` delegates to the sync `shutdown`, but the reverse is not true — a `shutdownAsync`-only handler gets no flush on the synchronous path. Implementing both covers either path. The `DispatchSemaphore` bridge in `shutdown` is safe here because Vapor invokes it from a non-cooperative thread.

Register the handler during application setup, after `Observe.start`:

```swift
app.lifecycle.use(LoggerShutdownHandler())
```

`Observe.shutdown()` drains already-buffered records, awaits the final export, and resets the SDK to its pre-init state. The ordering requirement is: `Observe.start` runs at bootstrap before any logging, and `LoggerShutdownHandler` is registered so `Observe.shutdown` executes during Vapor's graceful shutdown — after the last request handler completes and before the process exits.
