# Plan Review: OTLP/HTTP JSON exporter (review 2)

**Plan:** `.ai-factory/plans/03-otlp-http-json-exporter.md`
**Target repo:** `observe-swift`
**Risk Level:** 🟢 Low

## Scope verified against codebase

- Both target files are still new — `Sources/Observe/Export/Exporter.swift` and `Sources/Observe/Export/URLSessionExporter.swift` do not exist; `Sources/Observe/Export/` holds only `.gitkeep`. Paths correct.
- `ExportLogsServiceRequest` exists in `Sources/Observe/Model/Envelope.swift` and, like all envelope types there (`ResourceLogs`, `ScopeLogs`, `InstrumentationScope`), is declared with no access modifier → **internal**. This confirms the plan's rationale: the opaque `Data` seam needs no `public` access-level changes to `Model/`. ✅
- `Package.swift` targets `.macOS(.v13)` / `.iOS(.v16)`, swift-tools 5.9, default (minimal) concurrency checking. `URLSession.data(for:)` async is available since macOS 12 / iOS 15 → valid on both deployment targets. ✅
- No existing exporter or transport code to conflict with; `Public/Observe.swift` is just the namespace enum. No wiring collisions.

### Context Gates

- **Architecture (`/Users/max/projects/observability/.ai-factory/ARCHITECTURE.md`):** ALIGNED. The `Exporter` seam + silent degradation implements the "OTLP is the only contract" and "never break the host" principles. Taking pre-encoded `Data` keeps `Export/` from encoding anything backend-specific; no boundary violation.
- **Rules (`.ai-factory/RULES.md`):** absent — `WARN` (optional, non-blocking).
- **Roadmap (`.ai-factory/ROADMAP.md`) at swift sub-repo:** not resolved for this slice — `WARN` (non-blocking); milestone linkage not asserted.
- **Skill-context (`aif-review/SKILL.md`):** absent — no project-specific review overrides apply.

## Review-1 findings — disposition

All three findings from review 1 are resolved in this revision:

1. **(Was: Should fix) `URLSession` not guaranteed `Sendable`** — RESOLVED. Task 2 now mandates marking the struct `@unchecked Sendable` with a one-line justification (`URLSession` thread-safe by docs; only other field `endpoint: URL` is `Sendable`), and explicitly warns not to rely on implicit `URLSession: Sendable` across Apple vs. swift-corelibs-foundation. This is the correct, portable mitigation.
2. **(Was: Minor) No request timeout** — RESOLVED. Task 2 now sets `request.timeoutInterval` ≈ 5s with the rationale that a dead endpoint must degrade promptly rather than hang on the 60s default.
3. **(Was: Nit) Dependency-rule wording** — RESOLVED. Task 1 reworded to "`Export/` depends on nothing beyond Foundation in this slice; `Model/` ownership of OTLP encoding stays upstream." Accurate.

## Findings (this review)

### 1. (Nit, non-blocking) Optional `onError` closure would reintroduce a sendability concern

Task 2 lists an optional "internal no-op `onError` closure" as a possible lightweight diagnostic. If implemented as a stored closure on an `@unchecked Sendable` struct, it should be typed `@Sendable` (e.g. `(@Sendable (Error) -> Void)?`) to stay honest with the conformance, since the struct crosses the batcher's actor boundary. The plan already offers "or nothing" as the alternative — preferring "nothing" in this slice avoids the issue entirely. No action required; flagging so the implementer doesn't add a non-`@Sendable` closure.

### 2. (Advisory) Response status extraction detail

Task 2 says to accept only 200/204 from the returned response. The implementer must cast the `URLResponse` to `HTTPURLResponse` to read `.statusCode`; a non-HTTP response (shouldn't occur for an HTTP endpoint) should be treated as silent failure. This is an obvious implementation detail consistent with the never-throw contract — noted only for completeness.

## Positive Notes

- The revision tightened exactly the points raised in review 1 without scope creep — the `@unchecked Sendable` justification and the prompt-degradation timeout are both now first-class requirements.
- Pre-encoded `Data` seam remains the right call: verified that the `Model` envelope types are internal, so this avoids any access-level churn and keeps `Export/` decoupled.
- Accepting both 200 (generic OTLP/HTTP, with body) and 204 (Loki native OTLP, No Content) is correct and well-justified inline.
- Task 3's protocol-as-injection-seam framing keeps `AsyncHTTPClient` out of core and documents the swift-corelibs-foundation `URLSession.data(for:)` Linux watch-point as documentation only — architecturally sound, no premature dependency.

## Verdict

The plan is implementable, architecturally aligned, and all prior-review findings are addressed. Remaining items are nits/advisories that do not block implementation.

PLAN_REVIEW_PASS
