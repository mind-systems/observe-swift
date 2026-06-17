# Plan Review: Correlation core — trace/span ids + `withSpan`

**Plan:** `06-correlation-core-trace-span-ids-startspan-withspan.md`
**Risk Level:** 🟢 Low

## Verdict

The plan is accurate against the current codebase, technically sound, and its design
decisions are well-reasoned and explicitly justified. Every claim it makes about the
existing task-05 ambient layer and the frozen contract was verified and holds. No
blocking issues found.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. The new files
  (`Context/TraceID.swift`, `Context/Span.swift`) sit in the `Context/` layer, which
  matches the documented module map (`Context/ # @TaskLocal span context storage`).
  The dependency rule `Context/ → Model/ only` is not violated: `Span.swift` references
  only intra-layer symbols (`getActiveContext`, `runWithContext` in `Ambient.swift`;
  `TraceContext`, which actually lives in `Context/`, not `Model/`), and `TraceID.swift`
  imports nothing internal. Keeping everything `internal` with public exposure deferred
  to task 08 matches `Public/ → all internal modules`.
- **Rules (`.ai-factory/rules/base.md`):** PASS. English-only and internal-access
  conventions are honored; no explicit blocking criteria triggered.
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS with one note (see WARN-1). The plan maps
  directly to the milestone "Correlation core — trace/span ids + `startSpan`/`withSpan`"
  and is consistent with the surrounding milestone ordering (log-stamping belongs to
  milestone 08).

## Verified Claims (all correct)

- **`runWithContext` signature.** The async overload is exactly
  `runWithContext<T: Sendable>(_ ctx:, _ body: @Sendable () async throws -> T) async rethrows -> T`
  (`Ambient.swift:27`). Decision #2 (propagating `<T: Sendable>` + `@Sendable`) is
  required for `withSpan` to compile — confirmed.
- **`TraceContext` shape.** `struct TraceContext: Sendable, Equatable { traceId; spanId; traceFlags: Int }` (`TraceContext.swift:8`). The `withSpan` constructor call in Task 2 matches the memberwise initializer field-for-field.
- **`traceFlags` default = 1.** `contract/golden-record.json:27` pins `"flags": 1`, and the
  spec describes flags as the W3C trace-flags byte (bit 0 = sampled). Decision #1 is correct and keeps the task-10 conformance record matching.
- **Id format.** Contract requires lowercase-hex `traceId` (32) / `spanId` (16)
  (`otlp-logging-contract.md:20`, `:91`). The zero-padding mandate (decision #4, "do NOT
  use `String(value, radix: 16)`") correctly forestalls the dropped-leading-zero bug.
- **`Task.detached` carve-out.** Documented in `Ambient.swift:4-6,24-25` and exercised in
  `AmbientContextTests.testDetachedTaskDoesNotInherit`. Re-asserting it at the span layer
  (Task 3) is appropriate.
- **No manifest migration needed.** SwiftPM auto-discovers sources under the target
  directory, so adding two files to `Context/` requires no `Package.swift` edit. (Worth
  stating in the plan, but not a defect.)
- **Trailing-closure call site.** `withSpan(_ name: String? = nil, _ body: ...)` resolves
  `await withSpan { ... }` to bind the trailing closure to `body` with `name` defaulted —
  the test call sites are valid Swift.

## Findings

### WARN-1 — Milestone DoD says "logs inside `withSpan` carry the span ids", but `log()` does not exist yet
The ROADMAP milestone and its *Done when* clause mention "`log` stamps `traceId`/`spanId`
from the active context." There is currently **no `log()` builder** — `LogRecord` exposes
optional `traceId`/`spanId`/`flags` fields (`LogRecord.swift:10-12`) but nothing reads
ambient context, and `Public/Observe.swift` is an empty namespace. The plan correctly
defers `log()` to milestone 08 (Public API: init + log) and verifies only the
*active-context* half here (`getActiveContext()` inside `withSpan`). This is the right
scoping, but the plan's Settings line ("logs/active-context inside `withSpan` carry the
span ids") slightly overstates what Task 3 proves — no test asserts a *log record*
carries the ids, because there is no log path. **Recommendation:** reword the testing
note to "active-context inside `withSpan`" and add a one-line forward reference that the
end-to-end "logs carry span ids" assertion lands in milestone 08. Non-blocking.

### WARN-2 — `startSpan` deferral is consistent here but leaves a contract-vocabulary gap to track
Decision #3 defers `startSpan` (the contract `otlp-logging-contract.md:101` and the
milestone title both list `startSpan`/`withSpan`). The reasoning — a manual
`startSpan`/`end` pair does not map onto `@TaskLocal`'s scope-based binding, and there is
nothing to record at `end` in v0 — is sound and explicitly flagged. Just ensure the
public-API conformance milestone (the "Public API matches `observe-contract@v0.1.2`
vocabulary" acceptance line in ROADMAP) does not later fail because `startSpan` is
absent. **Recommendation:** confirm milestone 10/conformance treats `startSpan` as
"deferred-to-Tempo" rather than "missing." Non-blocking for this task.

### Nits (optional)
- Task 1's RNG sketch `var rng = SystemRandomNumberGenerator(); rng.next()` is valid
  (`next()` is `mutating`, hence `var`). Equivalently `UInt64.random(in: .min ... .max)`
  avoids the explicit `var`/generator. Either is fine; no change required.
- The "lowercase hex only" test asserts `string == string.lowercased()`. Since the digits
  `0-9` and `a-f` are lowercase-invariant this is a tautology-safe check; the
  `^[0-9a-f]{n}$` character-set check is the load-bearing assertion. Keeping the
  character-set check (not `NSRegularExpression`) is the right call. No change required.

## Positive Notes

- Decision #4 pre-empts the single most common implementation bug in this exact task
  (leading-zero truncation via `String(_, radix:)`) and pins it with a deterministic
  `hex16(1)`/`hex16(0xff)`/`hex16(0)` test — excellent.
- Keeping `hex16` `internal` purely to make zero-padding deterministically testable is a
  thoughtful testability decision.
- The plan correctly anchors `traceFlags = 1` to the golden record rather than inventing a
  value, and correctly specifies flag *inheritance* (not regeneration) for nested spans.
- File paths, layer placement, access control, and the no-Foundation / no-Swift-Crypto
  constraint all match the architecture and contract exactly.

PLAN_REVIEW_PASS
