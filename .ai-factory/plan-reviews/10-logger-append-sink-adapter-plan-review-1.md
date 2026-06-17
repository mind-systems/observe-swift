# Plan Review: `Logger.append` sink adapter (plan 10 / note 09)

**Plan:** `.ai-factory/plans/10-logger-append-sink-adapter.md`
**Scope reviewed:** plan correctness vs. actual codebase, file paths, API usage, architectural fit, missing steps.
**Risk Level:** 🟢 Low

## Verification against the codebase

Every concrete claim the plan depends on was checked at the source and holds:

- **`Observe.log(.info, msg, attrs: ["svc": svc])`** — matches `Sources/Observe/Public/Logging.swift:16`. The function is synchronous, non-`async`, non-throwing; pre-init it silently `return`s (line 17). The plan's "safe to call from inside `actor Logger` without awaiting" is correct.
- **Non-blocking hand-off** — `Batcher.enqueue` is `nonisolated func enqueue` (`Sources/Observe/Export/Batcher.swift:59`), so `Observe.log` truly hands off without `await`. The plan's central correctness premise is sound.
- **`Observe.shutdown()`** — exists at `Logging.swift:58`, `async`, drains the batcher (`batcher.shutdown()`) and clears state. Matches Task 2/Task 3 description.
- **`Observe.start(InitOptions(...))`** — `Runtime.swift:48`; `InitOptions` fields `project`, `service`, `endpoint`, `exporter`, `batch`, `onError` all exist (`InitOptions.swift`). The plan only names the broker-relevant subset — accurate.
- **Host-injected exporter for the Linux/Vapor `AsyncHTTPClient` watch-point** — backed by `InitOptions.exporter` (the `Exporter` protocol seam) and explicitly called out in ROADMAP lines 10/27. Correct and well-motivated.
- **Reserved `level` key → dropped + `onError(reservedAttributeOverridden)`** — `Logging.swift:22-24`, `ObserveError.swift`. The plan's "`svc` becomes an attribute, identifying set stays `project`/`service`/`level`" is consistent with the attribute-discipline contract.
- **File paths** — `Sources/Observe/Public/Logging.swift` and `Runtime.swift` (Task 3) exist. `docs/` does not yet exist; Task 1 creating `docs/broker-integration.md` is a new-file/new-dir add, which is fine.
- **`CLAUDE.md` doc pointer (Task 4)** — observe-swift `CLAUDE.md` currently has no Documentation section. Adding a single pointer is consistent with the global rule that the documentation index lives in CLAUDE.md (not a README).
- **Cross-references** — "note 09 Out of scope" (the adapter note, which has that section) and "Verification milestone (note 10)" (`10-conformance-test.md`) are both resolved correctly despite the plan-number/note-number offset (plan 10 ↔ note 09).

## Context Gates

- **Architecture** (`.ai-factory/ARCHITECTURE.md` present) — `WARN`/none. The plan's decision to keep `LoggerShutdownHandler` out of the compiled SDK (Vapor `LifecycleHandler` ⇒ never a core dep) directly honors the zero-dep, Foundation-only core boundary (ROADMAP line 9). No boundary violation.
- **Rules** (`.ai-factory/rules/base.md` present) — none. Doc-style constraints (English, behavior-not-code, no directory trees) are explicitly restated in Task 1.
- **Roadmap** — `WARN`/none. The adapter milestone exists under `### Adapters` and the plan links to it; the plan's "Done-when" correctly delegates the conformance clause to milestone 10 rather than duplicating it.

## Architectural assessment

The plan's strongest judgment is recognizing there is **no plugin seam to build** in this repo: unlike observe-js (real `winston-transport` subclass), the broker's custom `actor Logger` has no transport interface, so the SDK-side deliverable is genuinely a one-line call site plus a reference guide — not a compiled adapter class. Treating the broker repo as out of scope and shipping a reference integration guide + read-only guarantee verification is the right scope for an SDK-side milestone. No SDK code changes are warranted, and the plan correctly avoids inventing them.

## Observations (non-blocking, optional)

These are suggestions, not defects — none block implementation:

1. **Doc-only deliverable.** The entire milestone produces documentation plus a read-only check (Task 3). That is appropriate here, but it means the ROADMAP "Done-when" clause *"ships records that pass conformance"* is satisfied only indirectly (by milestone 10) — the plan already states this in its Boundaries section, so expectations are aligned. Worth keeping the cross-link tight so the milestone isn't later read as "verified end-to-end here."

2. **`trace_id` auto-stamping is unmentioned in the guide outline.** `Observe.log` auto-stamps the active trace/span (`Logging.swift:29`, `getActiveContext()`). Span/propagation wiring is correctly out of scope (note 09), but a one-sentence note in the guide — "if a span is active, records inherit `trace_id` automatically; no sink change needed" — would preempt a predictable broker-side question. Optional.

3. **Vapor `LifecycleHandler` API surface.** Task 2 specifies `shutdownAsync` with a sync `shutdown` fallback calling `await Observe.shutdown()`. That matches Vapor's `LifecycleHandler`; since it ships as a copy-paste snippet pinned to the broker's Vapor version, flagging in the snippet that the async/sync method names track the broker's Vapor major version would save a future mismatch. Optional.

## Positive notes

- Boundaries-and-assumptions section is unusually rigorous — each "gap" is a deliberate, justified scoping decision, and each was independently confirmed against the source.
- Task 3 (read-only guarantee verification with a "fix minimally if violated" escape hatch) is a good safety valve that keeps the doc honest against the actual SDK behavior.
- API usage, signatures, and file paths are all accurate — no invented symbols, no wrong paths.

No critical issues. No missing migrations (none applicable — doc + read-only verification). No security concerns.

PLAN_REVIEW_PASS
