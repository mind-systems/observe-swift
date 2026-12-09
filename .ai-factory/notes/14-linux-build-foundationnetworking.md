# 14 — Build the `Observe` module on Linux (FoundationNetworking)

**Task:** ROADMAP → Follow-ups → "Linux build: import `FoundationNetworking`"
**Contract:** none — a build-surface change; the OTLP/HTTP behaviour and the public API stay as they are.
**Depth:** small change, but without it the `Observe` product does not compile for its second consumer platform.

## Problem

The tradeoxy broker also builds on Linux (Docker image `swift:6.0-jammy`, Vapor). On Linux, swift-corelibs-foundation keeps `URLSession`, `URLRequest`, `HTTPURLResponse` and the rest of the URL-loading types in the separate module `FoundationNetworking`; `import Foundation` alone does not bring them in. The default exporter uses these types and imports only `Foundation`, so the `Observe` product fails to compile on Linux and the broker cannot depend on it there.

## The change

- Every source file in the `Observe` target that names a URL-loading type — `URLSession`, `URLRequest`, `HTTPURLResponse`, `URLResponse` — carries, directly after `import Foundation`, the conditional import:

  ```swift
  #if canImport(FoundationNetworking)
  import FoundationNetworking
  #endif
  ```

  The set of such files is read from the code, not from this note: at least the default exporter (`Export/URLSessionExporter.swift`); `Export/Exporter.swift`, `Public/InitOptions.swift` and `Public/Runtime.swift` name only `URL`, `Data`, `NSLock` or the `URLSessionExporter` type itself, all of which `Foundation` provides, so they take no import.
- On Apple platforms `FoundationNetworking` does not exist, `canImport` is false, and the compiled code is identical to today. The exporter's behaviour is unchanged on every platform: the same single POST, the same headers with `Content-Type` set last, the same 5-second timeout, the same silent degradation on any failure or non-2xx response.
- The doc comment on the `Exporter` protocol (`Export/Exporter.swift`) states the toolchain boundary below: `URLSessionExporter` is the default on every platform, Linux included from Swift 6.0; an older Linux toolchain, or a host that wants a NIO-native transport, injects its own exporter. It no longer calls `URLSessionExporter` Apple-only or names `AsyncHTTPClient` as the Linux default. Comment-only change.
- `Package.swift` needs no platform change: `platforms` lists Apple deployment targets only, and Linux builds without a declaration. No new dependency; the module stays Foundation-only.

## Toolchain boundary

The default `URLSessionExporter` uses the async `URLSession.data(for:)`. In swift-corelibs-foundation that API exists from Swift 6.0, so the minimum Linux toolchain for the default exporter is **Swift 6.0**. A host on an older Linux toolchain injects its own `Exporter` through `InitOptions.exporter` — the existing seam, unchanged. An `AsyncHTTPClient`-backed exporter is an option for a host that wants a NIO-native transport; `AsyncHTTPClient` stays out of the core.

## Edge cases / watch

- A new source file that names a URL-loading type takes the same conditional import; the module compiles on Linux only while every such file carries it.
- The `@unchecked Sendable` conformance of `URLSessionExporter` stays: `URLSession` carries no formal `Sendable` conformance in older corelibs either.

## Out of scope

Any change to exporter behaviour, retry, headers or the public API; a Linux transport other than `URLSession`; an `AsyncHTTPClient` dependency.

## After

The `Observe` product compiles on Linux with Swift 6.0 or newer and on Apple platforms exactly as before; the default `URLSessionExporter` delivers on both; a host on an older Linux toolchain injects its own `Exporter`.
