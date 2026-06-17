# 07 — Carrier-agnostic propagation

**Task:** ROADMAP → Core → "Carrier-agnostic propagation"
**Contract:** `observe-contract@v0.1.2` (Trace-context propagation: carrier-agnostic `inject`/`extract`; W3C `traceparent`; HTTP headers and gRPC metadata are both just carriers)
**Depth:** full — the broker is mid-chain, so both directions matter here.

## Goal

`inject`/`extract` the active trace context as a W3C `traceparent` over an abstract string carrier, so core depends on **no transport library** — the broker supplies HTTP headers (inbound webhook) and gRPC metadata (outbound) as carriers.

## Design (recommended signatures)

```swift
public protocol Carrier {
  func get(_ key: String) -> String?
  mutating func set(_ key: String, _ value: String)
}
public struct DictionaryCarrier: Carrier { public init(_ dict: [String: String] = [:]); /* ... */ }

public func inject(into carrier: inout some Carrier)        // writes traceparent from active context
public func extract(from carrier: some Carrier) -> TraceContext?  // nil if absent/malformed
```

- **`inject`:** read `getActiveContext()`; if present, write `traceparent = "00-<traceId>-<spanId>-<2-hex flags>"` (lowercase). Optional `tracestate` pass-through. No-op if no active context.
- **`extract`:** read `traceparent`, split on `-` into `version-traceId-spanId-flags`; validate (32-hex / 16-hex, version `00`, non-all-zero); return `TraceContext?`. The host binds it ambiently via `runWithContext` (task 05) for the inbound scope — `extract` itself does not bind.
- **Broker = middle of the chain (the Swift integration shape):** `extract` from the **incoming webhook's HTTP `traceparent` header**, then `inject` into the **outgoing gRPC metadata** — both are just `Carrier`s the broker passes in. **No `grpc-swift` dependency in core** (Q6).

## Edge cases / watch

- Malformed `traceparent` (wrong arity, bad lengths, non-hex, all-zero) → ignored safely, `extract` returns `nil`; never throws.
- gRPC metadata under the lowercase key `traceparent`; the metadata object is the host's carrier, never referenced by core.

## Out of scope

Span creation (task 06). Wiring `extract`/`inject` into the broker's actual Vapor/gRPC interceptors (host integration, not the SDK).

## Done when

`inject` → `extract` round-trips over a plain `DictionaryCarrier`; a malformed `traceparent` yields `nil` without throwing; the same W3C value works for an HTTP header carrier and a gRPC-metadata carrier.
