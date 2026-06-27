# Plan: init: add headers param

## Context
Allow callers to supply custom HTTP headers (e.g. `Authorization: Basic …` for an authenticated OTLP endpoint) through `InitOptions`, applied by the built-in `URLSessionExporter` without ever overriding the mandatory `Content-Type`.

> Note: spec `.ai-factory/notes/13-init-headers-param.md` references an `init(endpoint:resource:onError:)` signature, but the actual public API is `Observe.start(InitOptions)` (`Sources/Observe/Public/Runtime.swift`) with config carried by `InitOptions` (`Sources/Observe/Public/InitOptions.swift`). This plan targets the real code path.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Tasks

### Phase 1: Transport

- [x] **Task 1: Accept and apply custom headers in `URLSessionExporter`**
  Files: `Sources/Observe/Export/URLSessionExporter.swift`
  Add a stored `private let headers: [String: String]` property. Extend `init` to `init(endpoint: URL, headers: [String: String] = [:], session: URLSession = .shared)` and assign it. In `export(_:)`, after `request.httpMethod = "POST"` and **before** the existing `request.setValue("application/json", forHTTPHeaderField: "Content-Type")` line, loop over `headers` calling `request.setValue(value, forHTTPHeaderField: key)`. Keep `Content-Type` as the last `setValue` so custom headers can never override it. Empty dict → loop is a no-op, behavior identical to today. The default `[:]` keeps existing call sites compiling.

### Phase 2: Public surface & wiring

- [x] **Task 2: Add `headers` to `InitOptions`** (depends on Task 1)
  Files: `Sources/Observe/Public/InitOptions.swift`
  Add `public var headers: [String: String]` with a doc comment (e.g. "Custom HTTP headers applied by the built-in `URLSessionExporter`, e.g. `Authorization`. Ignored when a custom `exporter` is supplied — host-injected exporters handle their own auth."). Add the parameter to the memberwise `init` as `headers: [String: String] = [:]`, placed after `exporter`/`batch` and before `onError` to preserve trailing-closure ergonomics; assign `self.headers = headers`. The `[:]` default keeps existing callers source-compatible.

- [x] **Task 3: Pass `options.headers` into the built-in exporter** (depends on Task 2)
  Files: `Sources/Observe/Public/Runtime.swift`
  In `Observe.start(_:)`, change the fallback exporter construction from `URLSessionExporter(endpoint: options.endpoint)` to `URLSessionExporter(endpoint: options.endpoint, headers: options.headers)`. Leave the `options.exporter ?? …` precedence untouched so a host-injected exporter still bypasses `headers` (it owns its own auth per the `Exporter` protocol seam).
