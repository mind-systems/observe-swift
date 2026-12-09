# Plan: Linux build: import `FoundationNetworking`

## Context
On Linux, swift-corelibs-foundation keeps the URL-loading types in the separate `FoundationNetworking` module. This plan adds a conditional import of that module to each `Observe` source file that names one of those types, so the `Observe` product compiles on Linux with Swift 6.0 or newer (the tradeoxy broker's `swift:6.0-jammy` image). On Apple platforms the compiled code stays exactly the same. The spec is `.ai-factory/notes/14-linux-build-foundationnetworking.md`.

What the code shows now:
- `Sources/Observe/Export/URLSessionExporter.swift` is the only file in the `Observe` target that names `URLSession`, `URLRequest`, `HTTPURLResponse` or `URLResponse`. It has only `import Foundation`.
- `Export/Exporter.swift`, `Public/InitOptions.swift` and `Public/Runtime.swift` name only `URL`, `Data`, `NSLock` or the `URLSessionExporter` type. They need no new import, as the spec says.
- The `Exporter` protocol's doc comment (`## Host injection` section in `Export/Exporter.swift`) already states the boundary the spec requires: `URLSessionExporter` is the default on every platform, Linux included from Swift 6.0 through FoundationNetworking. An older Linux toolchain or a NIO-native host injects its own exporter, and `AsyncHTTPClient` is never a core dependency. It does not call the exporter Apple-only. That comment-only part is already done. The task only verifies it and changes nothing.
- `Package.swift` lists Apple platforms only and has no dependencies. It stays unchanged.

Assumption on scope: the spec limits the change to the `Observe` target. `Tests/ObserveTests/LiveSmokeTests.swift` also uses `URLSession`/`URLRequest`/`HTTPURLResponse`, and its header comment still describes `AsyncHTTPClient` as the Linux production path. Both are out of scope here: the broker uses only the product, never the test target. The implementer must not edit them.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Tasks

### Linux build surface

- [ ] **Add the conditional `FoundationNetworking` import to the default exporter**
  Files: `Sources/Observe/Export/URLSessionExporter.swift`
  Directly after the existing `import Foundation` line, add exactly:
  ```swift
  #if canImport(FoundationNetworking)
  import FoundationNetworking
  #endif
  ```
  Do not change anything else in the file. Keep these as they are:
  - the single POST
  - the custom headers, applied before `Content-Type`, which is set last
  - `timeoutInterval = 5`
  - the 200/204 success check and silent swallowing of every error
  - the `extension URLSessionExporter: @unchecked Sendable {}` conformance and its comment (the spec's edge cases say the `@unchecked Sendable` stays)

  Before editing, re-run a content search over `Sources/Observe` for `URLSession|URLRequest|HTTPURLResponse|URLResponse`. Any other file that names one of those types, rather than just the `URLSessionExporter` type, gets the same three lines after its `import Foundation`. At planning time the only such file is `URLSessionExporter.swift`. No other files change.

- [ ] **Confirm the `Exporter` doc comment states the toolchain boundary** (depends on the import task)
  Files: `Sources/Observe/Export/Exporter.swift`
  Check the `## Host injection` paragraph of the `Exporter` protocol's doc comment against the spec's "Toolchain boundary" section. It must say:
  - `URLSessionExporter` is the default on every platform, Linux included from Swift 6.0
  - an older Linux toolchain, or a host that wants a NIO-native transport, injects its own exporter
  - `AsyncHTTPClient` is never a core dependency
  - it does not call `URLSessionExporter` Apple-only and does not name `AsyncHTTPClient` as the Linux default

  The current text already meets all of these, so expect no edit. If any of it has drifted, fix only the comment text. Do not touch code.

### Verification

- [ ] **Build and test on macOS; build on Linux if Docker is available** (depends on both tasks above)
  Files: none (commands only)
  1. Run `swift build` and `swift test` in the repo root on macOS. Both must pass unchanged, which shows that `canImport` is false on Apple platforms and the code is identical there. The live smoke test may `XCTSkip` when Loki is down. That is expected.
  2. If `docker` is available, also build the library product in the broker's image to show it compiles on Linux:
     ```
     docker run --rm -v "$PWD":/src -w /src swift:6.0-jammy swift build --product Observe
     ```
     Do not run `swift test` there: the test target's out-of-scope `URLSession` use is expected to fail on Linux. If Docker is not available, record that the Linux build was not checked locally, and do not add Docker or CI configuration.