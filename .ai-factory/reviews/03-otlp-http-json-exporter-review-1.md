# Code Review: OTLP/HTTP JSON exporter (review 1)

**Plan:** `.ai-factory/plans/03-otlp-http-json-exporter.md`
**Target repo:** `observe-swift`
**Files reviewed:** `Sources/Observe/Export/Exporter.swift`, `Sources/Observe/Export/URLSessionExporter.swift`
**Risk Level:** 🟢 Low

## Scope

Two new files, both additive; no existing code modified. The `.ai-factory/*` additions are plan/review artifacts, not code. Reviewed the two Swift files in full against the surrounding `Model/` envelope types and the plan.

## Verification performed

- **`swift build`** — clean, no errors.
- **`swift build -Xswiftc -strict-concurrency=complete`** with both Export files force-recompiled — clean, **no `Sendable` warnings**. This is the plan's central risk (review-1 of the plan flagged `URLSession` non-`Sendable`); the `extension URLSessionExporter: @unchecked Sendable {}` mitigation compiles cleanly under complete concurrency checking and correctly satisfies the `Exporter: Sendable` requirement.

## Correctness assessment

- **Never-throws contract — upheld.** `export(_:)` is non-`throws`; the `try await session.data(for:)` is wrapped in `do/catch` that swallows all errors, and the non-2xx path `return`s normally. No path rethrows into the caller. Matches ARCHITECTURE "never break the host."
- **Request shape — correct.** `POST`, `Content-Type: application/json`, `httpBody = body`, `timeoutInterval = 5` so a dead endpoint degrades promptly. Consistent with the plan.
- **Status handling — correct.** 200 and 204 are accepted; everything else is silently dropped, matching generic OTLP/HTTP (200) and Loki's native OTLP endpoint (204).
- **Sendability — sound.** Stored `endpoint: URL` (Sendable) and `session: URLSession` (thread-safe, not formally Sendable) with `@unchecked Sendable` and a justification comment. Verified to cross the actor boundary cleanly under strict concurrency.
- **Docs/seam — present.** `Exporter.swift` documents the never-throw contract, host-injection seam, and the Linux/Vapor `URLSession.data(for:)` watch-point (Task 3). No `AsyncHTTPClient` dependency introduced; core stays zero-dep.

## Non-blocking observations (no action required)

1. **Non-`HTTPURLResponse` response is treated as success.** The status check lives inside `if let http = response as? HTTPURLResponse`; if the cast fails, the method returns without dropping. For an HTTP(S) endpoint the cast always succeeds, so this is not reachable in practice and does not violate the never-throw contract. Acceptable as-is.
2. **Only 200/204 count as success; other 2xx (e.g. 202) are dropped.** This exactly matches the plan's stated policy and the OTLP/Loki reality, so it is correct for the target backend. Flagged only for completeness should a future backend return 202.

Both items are consistent with the spec and the silent-degradation contract; neither is a defect.

## Verdict

The implementation matches the plan, builds clean (including under complete strict-concurrency checking), and faithfully encodes the never-throws / silent-degradation contract. No bugs, security issues, or correctness problems found.

REVIEW_PASS
