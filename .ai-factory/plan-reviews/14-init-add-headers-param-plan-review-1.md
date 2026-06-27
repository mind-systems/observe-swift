# Plan Review: 14-init-add-headers-param

**Plan:** `.ai-factory/plans/14-init-add-headers-param.md`
**Files Reviewed:** 3 target source files + spec note + ROADMAP + ARCHITECTURE
**Risk Level:** 🟢 Low

## Verdict

The plan is correct, well-scoped, and grounded in the actual code path. Every file path, symbol,
and signature in the plan matches the current source. The author explicitly caught and corrected
the stale spec note (which references a non-existent `init(endpoint:resource:onError:)` in a
non-existent `API.swift`) and re-targeted the real `Observe.start(InitOptions)` →
`URLSessionExporter` path. That correction is the single most important thing a plan here had to
get right, and it did.

## Verification against the codebase

- **Task 1 (`URLSessionExporter`)** — confirmed. Current `init(endpoint:session:)` and the
  `export(_:)` body match the plan exactly: `httpMethod = "POST"` then
  `setValue("application/json", forHTTPHeaderField: "Content-Type")`. Adding a `headers` loop
  before the `Content-Type` line and relying on `setValue` (overwrite semantics) means the SDK's
  `Content-Type` always wins — the override guard is real and correct. The default `[:]` preserves
  source compatibility.
- **Task 2 (`InitOptions`)** — confirmed. Current memberwise init order is
  `project, service, endpoint, exporter, batch, onError`. Inserting `headers: ... = [:]` between
  `batch` and `onError` keeps `onError` last for trailing-closure ergonomics and is fully
  source-compatible (all defaulted). `InitOptions: Sendable` holds — `[String: String]` is `Sendable`.
- **Task 3 (`Runtime.swift`)** — confirmed. The only `URLSessionExporter(` call site in `Sources/`
  is the fallback at `Runtime.swift:55`. The `options.exporter ?? …` precedence is untouched, so
  host-injected exporters correctly bypass `headers` and own their auth via the `Exporter` seam.

## Context Gates

- **Architecture (`ARCHITECTURE.md`):** PASS. The change stays within the `Export/` + `Public/`
  boundary; no dependency-rule violation. Note: the SDK's "attribute discipline" (low-cardinality
  identifying labels) governs *log record attributes*, not *HTTP transport headers* — so adding
  `Authorization` as a transport header does not touch that policy. No conflict.
- **Rules (`RULES.md`):** No file present — WARN (non-blocking, optional file absent).
- **Roadmap (`ROADMAP.md`):** PASS. The work is tracked as the open Phase 2 — Auth task
  (line 45: "`init`: add `headers` param"). Linkage is explicit. Recommend the implementation
  marks that item `[x]` on completion.

## Observations (non-blocking)

1. **No test for the override guard (WARN).** Settings declare `Testing: no`, and the plan honors
   that. However the spec note's own verification section proposed a test asserting both
   `Authorization` is sent *and* `Content-Type` cannot be overridden. Because this is a
   security-relevant transport path (`Authorization: Basic …`), a single mock-exporter/`URLProtocol`
   test pinning "custom `Content-Type` in `headers` does not win" would cheaply lock the guard
   against future regression. Optional given the explicit no-testing setting, but worth flagging.

2. **Doc-comment wording.** Task 2's suggested comment ("Ignored when a custom `exporter` is
   supplied — host-injected exporters handle their own auth") is accurate and matches Task 3's
   precedence behavior. Keep that sentence — it pre-empts the most likely caller confusion
   (setting both `exporter` and `headers` and wondering why headers vanish).

3. **Secret handling.** `Logging: minimal` plus the fact that the exporter never logs request
   headers means the `Authorization` value is not exposed in logs. No action needed; noted for
   completeness.

## Positive Notes

- Correctly diagnosed and routed around the stale spec/note signature drift — prevented an
  implementer from chasing a phantom `API.swift`.
- Dependency ordering between tasks (1 → 2 → 3) is correct and matches the compile dependency.
- Backward compatibility reasoning (`[:]` defaults at all three layers) is explicit and sound.
- Parameter placement reasoning (trailing-closure ergonomics) shows attention to Swift call-site
  idioms, not just compilation.

PLAN_REVIEW_PASS
