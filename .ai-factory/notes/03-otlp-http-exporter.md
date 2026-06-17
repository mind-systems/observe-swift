# 03 — OTLP/HTTP JSON exporter

**Task:** ROADMAP → Core → "OTLP/HTTP JSON exporter"
**Contract:** `observe-contract@v0.1.2` (Wire: OTLP/HTTP with JSON; never break the host)
**Depth:** full — the transport seam + the Linux watch-point are the load-bearing decisions.

## Goal

Take an already-assembled `ExportLogsServiceRequest` and POST it as OTLP/HTTP JSON to the configured endpoint, degrading silently — behind a protocol so the transport is swappable per host runtime.

## Design (recommended signatures)

```swift
public protocol Exporter: Sendable {
  func export(_ body: Data) async   // never throws into the caller
}

public struct URLSessionExporter: Exporter {
  public init(endpoint: URL, session: URLSession = .shared)
  // POST body via URLSession; content-type application/json; accept 200/204; swallow all errors
}
```

- **Default = `URLSessionExporter`** (Foundation, **zero-dep**): `URLSession.data(for:)` with a `POST` `URLRequest`, `content-type: application/json`. Accept **200/204**; any non-2xx or thrown error → swallow (optional diagnostic). **Never rethrow.**
- **`Exporter` is the escape hatch (Q2 seam):** the host can inject any conforming exporter without touching core — this is also how the Linux/Vapor path is served (below).
- No retry/queue here — buffering is the batcher (task 04). One stateless POST.

## Linux / Vapor watch-point (Q2)

- The broker (Vapor) may run on **Linux**, not only macOS/iOS. On swift-corelibs-foundation the async `URLSession.data(for:)` landed late and was historically buggy/missing on older toolchains. **Verify the default `URLSessionExporter` on the broker's target runtime at its pinned Swift version** before relying on it on Linux.
- The `Exporter` protocol is exactly the mitigation: **on Linux / inside Vapor, the host injects an `AsyncHTTPClient`-backed exporter** (SwiftNIO-native, running on the broker's event loop) without any change to core. Make this explicit — on Linux the default path may be `AsyncHTTPClient`-via-protocol rather than `URLSession`. `AsyncHTTPClient` is never a core dependency; it lives in the host-supplied exporter.

## Edge cases / watch

- **Never break the host:** every failure path returns normally; the exporter absorbs the network's unreliability.
- `Sendable` conformance: the exporter is held by the background-actor batcher (task 04); keep it value-type/`Sendable`.

## Out of scope

Batching, flush, bounded buffer (task 04). Record assembly (task 02). The concrete `AsyncHTTPClient` exporter (host-supplied, not in core).

## Done when

The default `URLSessionExporter` posts a payload local Loki accepts (verified live in task 11) and never throws on network error or non-2xx; a host can substitute a custom `Exporter` (e.g. `AsyncHTTPClient`-backed) without touching core.
