# Plan Review 2: 09 — Public API `init` + `log`

**Plan:** `.ai-factory/plans/09-public-api-init-log.md`
**Reviewed against:** full `Sources/Observe/` tree, `Tests/ObserveTests/`, `contract/fixtures/service-start.json`, `contract/golden-record.json`, `Package.swift`, and plan-review-1.
**Risk Level:** 🟢 Low — every critical issue raised in review-1 is resolved in this revision. Remaining findings are minor (illustrative-snippet call-label typos and a Linux watch-point) and do not block implementation.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. New public symbols land in `Public/`; `Level` stays physically in `Model/` while being promoted to public (flagged as a deliberate, justified exception); `Context/ → Model/` and `Model/ → nothing internal` boundaries are preserved. The renamed internal free functions stay in `Context/`.
- **Rules (`.ai-factory/rules/base.md`):** PASS. `log` remains synchronous, non-throwing, non-blocking; export stays behind the actor/protocol seam; ambient `@TaskLocal` untouched; no `print`/`os_log`.
- **Roadmap:** WARN (informational). Implements the Core milestone "Public API: `init` + `log`". Decision #6 pulls `withSpan`/`inject`/`extract` exposure into this task because no later task covers it — sound, and explicitly flagged as separable (Phase 3 lifts out wholesale if preferred).
- **skill-context (`.ai-factory/skill-context/aif-review/SKILL.md`):** absent — no project-specific overrides.

## Resolution of review-1 findings

All six are addressed:

1. **Module==namespace recursion trap** → decision #8 renames the internal free functions to `withSpanInternal`/`injectInternal`/`extractInternal` and has the public members delegate to those distinct names. Correct fix; `runWithContext`/`getActiveContext` correctly left unrenamed (no public member shadows them).
2. **Test migration for the rename** → Task 5 lists the explicit migration of `CorrelationTests.swift` and `PropagationTests.swift`. Verified against the actual call sites (`CorrelationTests` lines 92/105/109/139 use `withSpan`; `PropagationTests` uses `inject(into:)`/`extract(from:)` throughout). `runWithContext`/`getActiveContext` calls are correctly excluded.
3. **Orphan-`Batcher` timer leak on double init** → decision #2 + Task 2 now construct the exporter/batcher/`Runtime` *inside* the `install` `make` closure, run under the lock only when `runtime == nil`. A losing second `start` never builds a batcher. Matches `Batcher.init`'s timer-launch behavior (`Batcher.swift:42`).
4. **Test determinism vs. fire-and-forget `enqueue`** → Task 5 mandates a `waitUntil(deadline:condition:)` poll-until-present pattern, never a single-`flush()` assertion. Correctly grounded in the documented non-barrier semantics of `Batcher.flush()` (`Batcher.swift:64–74`).
5. **Failure-safe global reset** → Task 5 requires reset in `tearDown`/`addTeardownBlock`/`defer`, not a trailing line.
6. **Dead `logBeforeInit`** → decision #4 + Task 1 drop the case entirely; `ObserveError` carries only `alreadyInitialized` and `reservedAttributeOverridden(String)`.

## Verification against actual code (spot checks)

- `URLSessionExporter(endpoint:session:)` and `BatcherConfig()` defaults match the Task 2 construction snippet. `Exporter`/`URLSessionExporter`/`BatcherConfig` are already `public`.
- `LogRecord` field set (`traceId`/`spanId`/`flags`/`eventName` optional, omitted-when-nil) and `LogRecord.attributes(level:extra:)` level-first ordering match decisions #3/#5.
- Both `service-start.json` and `golden-record.json` fixtures confirm: `eventName` is a top-level record field; attributes are `level`-first then the extra; resource attribute order is `project` → `service.name` → `service.instance.id`; severity `9`/`"INFO"` for `.info`. Decision #3 deriving these from `Level.info.severityNumber`/`.severityText` is consistent with `Level.swift`.
- `AnyValue`/`KeyValue` provide the `.string/.int/.bool/.double` cases and `KeyValue(key:value:)` the converter needs (decision #5).
- `ExportLogsServiceRequest → resourceLogs[0].scopeLogs[0].logRecords` decode path exists in `Envelope.swift` and is `Codable`; scope `.default` is `{name:"observe", version:"0.1.0"}`.
- `actor SpyExporter` exists in `BatcherTests.swift` (same test target, reachable).

## Minor Issues / Improvements (non-blocking)

### 1. Call-label typos in the Phase 3 wrapper snippets
The rename keeps the internal signatures' argument labels (`inject(into:)`, `extract(from:)`), so the delegating calls must carry them. The plan's snippets in Task 4 read `injectInternal(&carrier)` and `extractInternal(carrier)` — as written these won't compile; they must be `injectInternal(into: &carrier)` and `extractInternal(from: carrier)`. (`withSpanInternal(name, body)` and `runWithContext(ctx, body)` are correct — those signatures use unlabeled parameters.) Trivial for the implementer, but worth correcting so the snippet isn't copied verbatim.

### 2. `NSLock.withLock` — Linux watch-point
Decision #2 chose `NSLock` explicitly for Linux/Vapor portability, then uses `lock.withLock { … }` in `current`/`clear`. `NSLocking.withLock` is `@available(macOS 13.0, …)` — fine for this package's declared platforms (`.macOS(.v13)`/`.iOS(.v16)` in `Package.swift`) — but its presence in older swift-corelibs-foundation toolchains is less certain, and the host broker is exactly the Linux/Vapor consumer the decision cites. The portability-guaranteed form is `lock.lock(); defer { lock.unlock() }` (matches `Exporter.swift`'s own "Linux / Vapor watch-point" caution). Recommend either using the explicit lock/unlock form or noting that `withLock` must be verified on the broker's pinned Linux Swift toolchain.

### 3. `InitOptions.endpoint` is required even when a custom `exporter` is supplied
`endpoint: URL` is non-optional, but Task 2 only reads it in the `?? URLSessionExporter(endpoint:)` fallback. A host (and the spy-based tests) injecting a custom `Exporter` must still pass an unused `endpoint`. Acceptable for v0, but worth a one-line doc note on `InitOptions` so the redundancy is intentional rather than surprising (tests will pass a dummy URL).

### 4. `waitUntil` helper already exists in `BatcherTests.swift`
A `private func waitUntil(...)` already lives in `BatcherTests.swift` (line 73). Because it's `private`, the new test files can't see it — so Task 5's "define a small `waitUntil` poll helper in the test file" is correct, but note this is a *second* copy. Optionally lift the existing one to non-private shared test scope to avoid drift. Cosmetic.

### 5. Public `withContext` sync overload signature is left implicit
Task 4 specifies the async `withContext` fully but says only "plus a sync overload wrapping the sync `runWithContext`". The sync internal overload is `runWithContext<T>(_:_ body: () throws -> T)` (no `Sendable` constraint, non-`@Sendable` body). The implementer should mirror that exactly rather than copy the async constraints. The two-overload-same-name pattern is already proven to compile in `Ambient.swift`, so overload resolution is not a concern — just spell the sync signature out.

## Positive Notes

- The revision is tightly grounded in the code: the lazy-construction `install(_ make:)` shape, the level-first attribute ordering, the fixture-pinned `service.start` shape (top-level `eventName` + dual `event.name` attribute, no trace fields), and the `ExportLogsServiceRequest` decode path all match the repo exactly.
- Decision #8's recursion analysis (module name == enum name defeats `Observe.`-qualification, forcing the `*Internal` rename) is precisely correct and is the kind of trap that compiles silently — calling it out and threading the consequent test migration through Task 5 is exactly right.
- The synchronous, non-throwing, non-blocking `log` contract is preserved end to end: NSLock-guarded holder, copy the `Batcher` reference under the lock, call `nonisolated enqueue` outside it, read `getActiveContext()` synchronously off the `@TaskLocal`.
- Test plan covers the full behavioral DoD — service.start shape, log shape with/without span, trace stamping, reserved-`level` override, Bool-not-coerced-to-int conversion, pre-init no-throw, idempotent init (exactly one `service.start`), and a plain-`import Observe` reachability test.

## Verdict

The plan is architecturally sound, fully grounded in the current code, and resolves every blocking issue from review-1. The remaining items are minor snippet-level corrections and a Linux watch-point — none require a replan. Cleared for implementation; fold in the minor notes opportunistically.

PLAN_REVIEW_PASS
