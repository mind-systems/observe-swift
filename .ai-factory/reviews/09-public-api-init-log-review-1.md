# Code Review: 09 — Public API `init` + `log` (review 1)

**Plan:** `.ai-factory/plans/09-public-api-init-log.md`
**Files reviewed (in full):** `Public/{Runtime,Logging,InitOptions,ObserveError,Correlation}.swift`; the `public`/rename diffs to `Context/{Carrier,Propagation,Span,TraceContext}.swift` and `Model/Level.swift`; tests `PublicAPITests.swift`, `PublicSurfaceTests.swift`, and the migrated `CorrelationTests.swift`/`PropagationTests.swift`.
**Risk Level:** 🟢 Low

## Verification performed

- `swift build --build-tests` (project's **default** settings, swift-tools 5.9) — **clean, no warnings/errors**.
- `swift build --build-tests -Xswiftc -strict-concurrency=complete` — one warning (see finding 1), pre-existing and non-blocking.
- `swift test` (full suite) run **2×** — **70/70 pass** both runs, no flakiness (the polling-based public-API tests are stable).

## Correctness assessment — production code

- **The critical recursion trap (plan decision #8) is correctly resolved.** Internal `withSpan`/`inject`/`extract` are renamed to `withSpanInternal`/`injectInternal`/`extractInternal`; the public `Observe.*` wrappers delegate to those distinct names, and `runWithContext`/`getActiveContext` are left unrenamed. No self-shadowing, no infinite recursion. Verified by the passing `PublicSurfaceTests` round-trips through the public methods.
- **Orphan-batcher leak avoided.** `ObserveState.install(_ make:)` constructs the exporter/batcher/`Runtime` **inside the closure, under the lock, only when `runtime == nil`**; a losing second `start` returns the existing runtime without calling `make`. `start` then emits `service.start` only on `didInstall`. `testIdempotentInit` confirms exactly one `service.start` and one `alreadyInitialized`.
- **`log` honors the synchronous/non-throwing/non-blocking contract.** It copies the `Runtime` out of the lock (`current` uses `lock.withLock`), then builds the record and calls `nonisolated enqueue` outside any lock; the non-`Sendable` `[String: Any]` is converted to `Sendable` `AnyValue`s synchronously and never crosses into the actor. Pre-init returns immediately (silent drop). `testPreInitSafety` confirms no export and no throw before `start`.
- **`service.start` matches the fixture shape**, severities single-sourced from `Level.info`, attributes `level`-first then `event.name`, `eventName` field set, unstamped (no trace fields). `testServiceStartShape` asserts all static fields + well-formed dynamic fields (valid `UInt64` time, valid `UUID` instance id).
- **`log` record + trace stamping**: severity from the level table, `body` = message, `level` attribute first, trace fields stamped from `getActiveContext()` (nil outside a span). `testTraceStamping` confirms 32/16-hex ids and `flags == 1` inside `withSpan`; `testLogShapeNoContext` confirms nil trace fields outside.
- **Reserved `level` + conversion**: caller `level` dropped (canonical wins) with `onError(.reservedAttributeOverridden("level"))`; `anyValue` is **Bool-first**, so `true` encodes as `.bool` not `.int`. Both confirmed by tests.
- **`flush`/`shutdown`** read `current` then `await` outside the lock (no deadlock); `shutdown` drains, then `clear()`s for re-init. Public access promotions (`Level`, `TraceContext`, `Carrier`, `DictionaryCarrier`) are exactly the minimum needed and `TraceContext` keeps only `public let` fields (no public init — hosts get it via `extract`), confirmed by `PublicSurfaceTests` obtaining it through `extract`.

## Findings

### 1. (Low — pre-existing, non-blocking) `Level.severity` trips `#MutableGlobalVariable` under strict concurrency

`swift build -Xswiftc -strict-concurrency=complete` warns: *static property 'severity' is not concurrency-safe because non-'Sendable' type '[Level : (number: Int, text: String)]' may have shared mutable state; this is an error in the Swift 6 language mode.*

- It is **pre-existing** — `static let severity` has existed in `Model/Level.swift` since task 02; it only surfaces now because making `Level` public recompiles the file under the strict flag. The project's **default** build (swift-tools 5.9, no strict flag) is clean, and `severity` is an immutable `let`, so there is no actual data race.
- Not a blocker for this task. When the package eventually moves toward the Swift 6 language mode, the trivial fix is to replace the labeled-tuple dictionary value with a small `Sendable` struct (or annotate the storage). Worth a tracking note, not a change here.

## Positive notes

- Tests correctly use **bounded polling** (`waitUntil`) for every "record present" assertion rather than a single `flush()`, exactly per the plan — and the suite is stable across two full runs.
- Global state is reset in `tearDown` (runs even on assertion failure), so no cross-test contamination; only `PublicAPITests` calls `start`, and `PublicSurfaceTests` never installs a runtime.
- The `@testable` test migration to the renamed internal symbols is complete and correct (`CorrelationTests` → `withSpanInternal`; `PropagationTests` → `injectInternal`/`extractInternal`), so the rename did not break the build.
- `PublicSurfaceTests` (plain `import Observe`) is a genuine compile-time guarantee of the consumer surface and even covers the `TraceContext`-via-`extract` constraint (no public init).

## Verdict

The public API is correct, faithful to the spec and the contract fixtures, and resolves every issue raised in plan review (recursion trap, orphan batcher, flush-race, failure-safe reset, dead error case). It builds clean under the project's settings and passes the full 70-test suite deterministically across two runs. The single finding is a pre-existing, non-blocking strict-concurrency/Swift-6 advisory on `Level.severity`, unrelated to this task's logic.

REVIEW_PASS
