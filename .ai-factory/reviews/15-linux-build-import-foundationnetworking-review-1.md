## Code Review Summary

**Files Reviewed:** 1 source file (`Sources/Observe/Export/URLSessionExporter.swift`), plus `Sources/Observe/Export/Exporter.swift` read to check its doc comment. The other changed files are the run's `.ai-factory/` plan and review artifacts.
**Risk Level:** 🟢 Low

### Context Gates
- **Architecture:** OK. The change keeps the zero-dependency, Foundation-only `Exporter` seam described in `ROADMAP.md` (Transport = `URLSession` behind an `Exporter` protocol). `Package.swift` is unchanged and no dependency was added.
- **Rules:** OK. No convention is broken. The added lines carry no plan-layer references.
- **Roadmap:** OK. The change matches the open contract line "Linux build: import `FoundationNetworking`" and its spec, `.ai-factory/notes/14-linux-build-foundationnetworking.md`, point by point:
  - The conditional import sits directly after `import Foundation`.
  - Exporter behaviour is unchanged: one POST, custom headers first and `Content-Type` last, a 5-second timeout, success on 200 or 204, and every error swallowed silently.
  - The `@unchecked Sendable` conformance is still there.
  - The `## Host injection` doc comment already states the Swift 6.0 boundary and that `AsyncHTTPClient` is never a core dependency, so no edit was needed.

### Critical Issues
None.

- I searched `Sources/Observe` again for `URLSession|URLRequest|HTTPURLResponse|URLResponse`. Only `URLSessionExporter.swift` names these types. `InitOptions.swift` and `Runtime.swift` name only the `URLSessionExporter` type, and `Exporter.swift` mentions `URLSessionExporter` only in a doc comment. None of them need the import, as the spec says.
- On Apple platforms `canImport(FoundationNetworking)` is false, so the compiled code is the same as before. The implementer's macOS `swift build` confirms this.
- I found nothing else in the target that would break on Linux:
  - All files import only `Foundation`.
  - `NSLock`, `NSLocking.withLock`, `URL` and `Data` all come from Foundation in Swift 6.0 corelibs (swift-corelibs-foundation).
  - Nothing imports `Darwin` or `os`, and nothing uses Apple-only APIs.
- The implementer's DEVIATION about `LiveSmokeTests.testLiveSmokeToLoki` is not caused by this change. The test fails the same way with the change stashed, and the reported cause ("record not found in Loki after 15 s") is local Loki state, not this diff. Treating it as out of scope is correct.
- The Linux build was not checked locally because Docker is not installed. The implementer recorded this as the plan required and added no Docker or CI configuration.

### Positive Notes
- The diff is minimal: the three lines the spec requires and nothing else.
- The import uses `canImport` rather than `#if os(Linux)`, so it also covers other corelibs platforms such as Windows and Android without special cases.
- The implementer re-checked which files need the import against the code rather than trusting the plan's list.

## Deferred observations
- Affects: unknown (a future task for the test target) — `Tests/ObserveTests/LiveSmokeTests.swift` uses `URLSession`, `URLRequest` and `HTTPURLResponse` without the conditional `FoundationNetworking` import, so `swift test` will not compile on Linux. Its header comment also still calls `AsyncHTTPClient` the Linux production path, which contradicts the boundary in the `Exporter` doc comment and in spec 14. This plan explicitly kept the test target out of scope, so a separate follow-up should fix both if the tests are ever meant to run on Linux.
- Affects: unknown (the broker's integration or a future CI task) — nothing has yet built the `Observe` product with `swift build --product Observe` on `swift:6.0-jammy`, so the Linux compile is still unconfirmed. The first build of the broker's Linux image, or a CI job if one is added later, should confirm it.

REVIEW_PASS