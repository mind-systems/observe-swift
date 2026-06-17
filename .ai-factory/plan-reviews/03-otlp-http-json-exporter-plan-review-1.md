# Plan Review: OTLP/HTTP JSON exporter (review 1)

**Plan:** `.ai-factory/plans/03-otlp-http-json-exporter.md`
**Target repo:** `observe-swift`
**Risk Level:** 🟢 Low

## Scope verified against codebase

- Both target files are new — `Sources/Observe/Export/Exporter.swift` and `Sources/Observe/Export/URLSessionExporter.swift` do not exist yet; `Sources/Observe/Export/` currently holds only `.gitkeep`. Paths are correct.
- `ExportLogsServiceRequest` exists in `Sources/Observe/Model/Envelope.swift` (the JSON-encoded payload the exporter will receive as `Data`). ✅
- Package targets `.macOS(.v13)` / `.iOS(.v16)`; `URLSession.data(for:)` async is available since macOS 12 / iOS 15, so the API call is valid on both deployment targets. ✅
- Swift tools 5.9, default (minimal) concurrency checking. ✅

### Context Gates

- **Architecture (`/Users/max/projects/observability/.ai-factory/ARCHITECTURE.md`):** ALIGNED. The `Exporter` seam + silent degradation directly implements Key Principles 1 ("OTLP is the only contract") and 2 ("never breaks the host"). Taking pre-encoded `Data` keeps `Export/` from encoding anything backend-specific. No boundary violation.
- **Rules (`.ai-factory/RULES.md`):** file absent — `WARN` (optional, non-blocking).
- **Roadmap:** no `.ai-factory/ROADMAP.md` resolved at the swift sub-repo for this slice — `WARN` (non-blocking); milestone linkage not asserted.
- **Skill-context (`aif-review/SKILL.md`):** absent — no project-specific review overrides apply.

## Findings

### 1. (Should fix) `URLSession` is not guaranteed `Sendable` on the macOS 13 SDK

Task 2 states: *"store `endpoint: URL` and `session: URLSession`, both `Sendable`."* `URL` is `Sendable`, but `URLSession` is an `NSObject` subclass and is **not** formally annotated `Sendable` in the macOS 13 / iOS 16 SDK (it is documented thread-safe, but that is not the same as a `Sendable` conformance). Because `URLSessionExporter` conforms to `Exporter: Sendable`, the compiler checks stored-property sendability for this explicit conformance and is likely to emit:

> stored property 'session' of 'Sendable'-conforming struct 'URLSessionExporter' has non-sendable type 'URLSession'

The plan should pre-empt this rather than assert `URLSession` is `Sendable`. Recommended mitigation, to add to Task 2:
- Mark the struct `@unchecked Sendable` (justified: `URLSession` is thread-safe, and the struct's only other field `URL` is `Sendable`), **or**
- Verify on the pinned toolchain whether the conformance compiles clean and only then rely on it.

This matters more given Task 3's whole point is Linux/Vapor portability — swift-corelibs-foundation's `Sendable` annotations diverge from Apple's, so the assumption should be explicit, not implied.

### 2. (Minor) No request timeout — silent failure can still mean a slow path

`URLSession.shared` uses a default `timeoutIntervalForRequest` of 60s. With an unreachable endpoint, each `export(_:)` can hang up to 60s before returning. The plan correctly defers retry/queue concurrency to the batcher (task 04), but a 60s hang per call is a worth-naming default. Consider setting `request.timeoutInterval` to a small value (e.g. 5–10s) in Task 2 so a dead endpoint degrades *promptly*, consistent with the "`log` returns promptly / export off the caller path" contract. Non-blocking — the batcher can also bound this — but cheap to specify here.

### 3. (Nit) Dependency-rule wording vs. actual dependency

Task 1 says `Export/` → `Model/` only, but the exporter takes opaque `Data` and "imports only Foundation." In this slice `Export/` does **not** actually depend on `Model/` — encoding lives upstream (batcher, task 04). The note is harmless but slightly misleading; consider rewording to "`Export/` depends on nothing beyond Foundation in this slice; `Model/` ownership of encoding stays upstream." No action required.

## Positive Notes

- **Taking pre-encoded `Data` is the right call.** It sidesteps the fact that all `Model` envelope types (`ExportLogsServiceRequest`, `ResourceLogs`, …) are currently `internal`, not `public` — a `Data`-typed seam needs no access-level changes and keeps `Export/` decoupled from `Model/` internals.
- Accepting **both 200 and 204** is correct: generic OTLP/HTTP success is 200 (with an `ExportLogsServiceResponse` body), while Loki's native OTLP endpoint returns 204 No Content. Good that both are covered.
- The never-throws / silent-degradation contract is faithfully encoded (no `throws` in the protocol signature; `try?` swallow; no rethrow), matching ARCHITECTURE Key Principle 2.
- The protocol-as-injection-seam framing (Task 3) cleanly keeps `AsyncHTTPClient` out of core and documents the Linux watch-point without adding a dependency. Architecturally sound.

## Verdict

The plan is implementable and architecturally aligned. Finding #1 (the `URLSession`/`Sendable` assumption) is a concrete API-usage assumption that should be corrected before implementation to avoid a concurrency-conformance warning and to keep the Linux portability story honest; findings #2–#3 are advisory. Addressing #1 in a revision is recommended before this plan is treated as final.
