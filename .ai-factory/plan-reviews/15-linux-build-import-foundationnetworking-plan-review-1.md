## Plan Review Summary

**Plan:** Linux build: import `FoundationNetworking` (spec `.ai-factory/notes/14-linux-build-foundationnetworking.md`, roadmap line "Linux build: import `FoundationNetworking`" under Follow-ups)

### Context Gates
- **Roadmap — OK.** The plan's title matches the open `[ ]` task "Linux build: import `FoundationNetworking`". That line's `Spec:` tag points to note 14, and I read the note in full. The plan follows it on every point: the same three-line import, the same reading of which files need it, no `Package.swift` change, no new dependency, a comment-only boundary for the `Exporter` doc comment, and `@unchecked Sendable` kept.
- **Architecture — OK.** `.ai-factory/ARCHITECTURE.md` and `docs/broker-integration.md` already say `URLSessionExporter` is the default on Linux from Swift 6.0 through `FoundationNetworking`, and that `AsyncHTTPClient` is never a core dependency. The plan matches both.
- **Rules — OK.** `.ai-factory/RULES.md` has no rule that touches this change. The import goes in no new file and adds no logging.

### Checking the plan against the code
- **The import is needed in only one file.** I searched `Sources/Observe` for `URLSession|URLRequest|HTTPURLResponse|URLResponse`. The only file that uses these types in code is `Export/URLSessionExporter.swift`. The other matches are:
  - `InitOptions.swift` names them only in doc comments.
  - `Runtime.swift` refers only to the `URLSessionExporter` type.
  - `Exporter.swift` names them only in its doc comment.

  Every source file imports only `Foundation`. None imports `Darwin` or `os`, or uses `os_unfair_lock` or `arc4random`. The only lock is `NSLock`, which corelibs Foundation provides. So no other Apple-only API should break the Linux build.
- **The doc comment is already done.** The `## Host injection` paragraph of the `Exporter` protocol already says all of the following:
  - `URLSessionExporter` works on every platform, Linux included from Swift 6.0 (via FoundationNetworking).
  - A host on an older Linux toolchain, or one that wants a NIO-native transport, injects its own exporter.
  - `AsyncHTTPClient` is **never** a core dependency.

  It does not call the exporter Apple-only. Expecting no edit is correct.
- **`Package.swift` needs no change.** It has tools 5.9, lists only macOS and iOS platforms, and has no dependencies.
- **The plan keeps the exporter's behavior.** The details it lists match the file: one POST, custom headers set before `Content-Type`, `timeoutInterval = 5`, success on 200 or 204, every error swallowed, and the `@unchecked Sendable` extension with its comment.
- **The build command works.** `swift build --product Observe` finishes on this macOS toolchain (Swift 6.4.2), so the command in step 2 is valid.
- **The Docker fallback is relevant here.** `docker` is not installed on this machine. The plan already says what to do then: note that the Linux build was not checked locally, and add no Docker or CI config. The implementer will need that path.
- **The test target is correctly out of scope.** `LiveSmokeTests.swift` uses `URLSession` without `FoundationNetworking`. The plan rightly keeps it out of scope and does not run `swift test` on Linux.

### Critical Issues
None.

### Positive Notes
- The plan says to repeat the file search before editing, so the set of files comes from the code and not from the plan. That matches what the spec asks for.
- It scopes the work to the shipped product, and says plainly what to do if the Linux check can't run.

## Deferred observations
- Affects: a future observe-swift task (the test target, outside note 14) — The header comment in `Tests/ObserveTests/LiveSmokeTests.swift` still says that "the broker uses an `AsyncHTTPClient`-backed exporter in production where `URLSession` is unavailable". After this task that contradicts the architecture and `docs/broker-integration.md`. The test target also uses `URLSession`, `URLRequest` and `HTTPURLResponse` without the conditional `FoundationNetworking` import, so `swift test` cannot compile on Linux. Both need a separate follow-up task in the roadmap if Linux CI for the test target is ever wanted.

PLAN_REVIEW_PASS