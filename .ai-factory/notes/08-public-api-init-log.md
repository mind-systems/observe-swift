# 08 — Public API: `init` + `log`

**Task:** ROADMAP → Core → "Public API: `init` + `log`"
**Contract:** `observe-contract@v0.1.2` (Public API & semantics; Resource attributes; `service.start` marker; oracle = `fixtures/service-start.json`)
**Depth:** full — the surface must match the family vocabulary.

## Goal

The two calls a host actually uses, wiring resource attributes, the restart marker, ambient trace stamping, batching, and silent degradation behind a minimal Swift API matching the cross-platform vocabulary.

## Design (recommended signatures + semantics)

```swift
public struct InitOptions: Sendable {
  public var project: String
  public var service: String
  public var endpoint: URL
  public var exporter: Exporter?          // default URLSessionExporter(endpoint:); host may inject (Linux/Vapor → AsyncHTTPClient)
  public var batch: BatcherConfig?
  public var onError: (@Sendable (Error) -> Void)?
}

public func initObserve(_ options: InitOptions)   // Swift `init` is reserved; surface as init(...) factory / `Observe.start`
public func log(_ level: Level, _ message: String, attrs: [String: Any]? = nil)
public func flush() async
public func shutdown() async
```

- **init:** generate `service.instance.id` (`UUID()`, WATCH-POINT #2); build the resource (`project`, `service.name`, `service.instance.id`); construct the exporter (default `URLSessionExporter`, or host-injected — task 03) + batcher (task 04); emit the **`service.start`** marker **field-for-field per `fixtures/service-start.json`** — INFO (severityNumber 9), the OTLP `eventName: "service.start"` field **and** an `event.name` attribute, `body.stringValue = "service.start"`, canonical `level` attribute first.
  - **Idempotent:** a second init is a no-op + diagnostic (first wins).
- **`log`:** build a `LogRecord` (severity from the level table); `body.stringValue = message`; merge `attrs` into record attributes; **always add the canonical `level` attribute** (canonical token, never a host raw level); stamp the active trace/span if present (task 06); enqueue via the batcher. **Never throws** — pre-init `log` drops + `onError`.
- **Reserved key:** the SDK owns `level`; a colliding `attrs` key → SDK value wins (diagnostic).

## Barrel / note-13 guard (Swift form)

Single module `Observe` ⇒ no inter-module re-export to forget; the public surface simply lives in `Public/` and is `public`. The structural guarantee: tests import `import Observe` (the consumer path), never an internal target. **If the package is ever split into `ObserveCore` + `Observe`, the public target must `@_exported import ObserveCore`** for the surface to remain reachable as `import Observe` — without it, that is exactly the observe-js note-13 bug.

## Edge cases / watch

- `init` collides with Swift's initializer keyword — surface the entry point idiomatically (e.g. a free `initObserve`/`Observe.start`) while keeping the *contract vocabulary* name in docs. Casing/idiom adapt; the conceptual names (`init`/`log`/`startSpan`/`withSpan`/`inject`/`extract`) do not.
- `service.start` must equal the fixture exactly, including attribute order (`level` then `event.name`) and the dual `eventName` field + `event.name` attribute.

## Out of scope

`startSpan`/`withSpan` bodies (task 06), the `Logger.append` sink adapter (task 09).

## Done when

init emits a `service.start` payload field-for-field equal to the fixture; `log` produces records that pass conformance and carry the active trace/span; both never throw (incl. pre-init `log`); the full public surface is reachable via `import Observe`.
