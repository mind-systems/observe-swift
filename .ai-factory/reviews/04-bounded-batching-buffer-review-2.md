# Code Review: 04 — Bounded batching buffer (review 2)

**Plan:** `.ai-factory/plans/04-bounded-batching-buffer.md`
**Files reviewed (in full):** `Sources/Observe/Export/Batcher.swift`, `Sources/Observe/Export/BatcherConfig.swift`, `Tests/ObserveTests/BatcherTests.swift`
**Prior review:** `.ai-factory/reviews/04-bounded-batching-buffer-review-1.md` (3 findings + 1 nit)
**Risk Level:** 🟢 Low

## Verification performed

- `swift build --build-tests -Xswiftc -strict-concurrency=complete` — clean, no warnings or errors.
- `swift test --filter BatcherTests` run **3×** — all **7** tests pass every run, no flakiness. New `testShutdownDrainsInFlight` passes (~0.03s each run).

## Disposition of review-1 findings

### 1. (Was Medium) Dead gate / in-flight-shutdown scenario unverified — **RESOLVED**
`SpyExporter` now gates correctly: `export(_:)` increments `callCount`, then `if isGated { await withCheckedContinuation { heldContinuation = $0 } }`, then appends the body. `armGate()` sets the flag `export` actually reads; `releaseGate()` resumes the held continuation. The dead `gate != nil` branch is gone.

The new **`testShutdownDrainsInFlight`** genuinely exercises the DoD scenario:
- `maxBatch: 1` + awaited `enqueueForTest` deterministically starts a drain that suspends inside the gated `export`.
- It asserts the mid-flight state (`callCount == 1` while `count == 0`) — proving the export is truly in-flight (body not yet recorded) — which is deterministic because `bodies.append` runs only after the continuation resumes.
- `shutdown()` is launched concurrently and only the `releaseGate()` lets it complete; the final `totalRecords == 1` confirms `shutdown()` awaited the in-flight export. I traced both scheduling interleavings (shutdownTask reaching `await exportTask?.value` before vs. after `releaseGate`) — both yield `total == 1`, so the test is robust, not flaky. Confirmed by 3× green runs.

### 2. (Was Low) `GatedSpyExporter` dead code — **RESOLVED**
Removed entirely (confirmed by reading the file end-to-end; only the single, corrected `SpyExporter` remains). The continuation-overwrite hazard is now an honest documented caveat ("Only one concurrent gated export is supported…") and no test arms a second concurrent gated export, so it is never triggered.

### 3. (Was Low) Init/shutdown timer race — **RESOLVED**
`startTimer()` now guards: `guard !isShutdown else { return }` before installing `timerTask`. This closes the window: if `shutdown()` ran before the deferred `startTimer` Task executes, the guard skips timer installation (no orphaned, never-cancelled timer); if `startTimer` ran first, the timer is installed and later cancelled by `shutdown`. There is no `await` between the guard and the `timerTask = Task{…}` assignment, so `shutdown` cannot interleave mid-`startTimer`. The chosen guard is a valid alternative to starting the timer synchronously in `init`.

### 4. (Was Nit) Test seams ship in the module — **OPEN (non-blocking, optional)**
`enqueueForTest`/`bufferedCount` remain `internal` (not behind `#if DEBUG`). Unchanged from review 1; still a cosmetic nit, not API surface (nothing public), and does not block.

## Production code re-confirmation

The `Batcher` core is unchanged except the `startTimer` guard, and remains correct: reentrancy-safe drain (batch popped before `await`), exact drop-oldest trim, single in-flight `exportTask`, and `flush()`/`shutdown()` correctly join-and-await the drain. `BatcherConfig` is unchanged and correct.

## New issues

None. The revisions are tightly scoped to the review-1 findings and introduce no regressions; the gate fix and the new in-flight test are correctly implemented, and continuation usage is leak-free across all tests (every armed gate is released; the one path that arms but never triggers an export resumes a `nil` continuation harmlessly).

## Verdict

All blocking findings from review 1 are resolved, the new in-flight-shutdown test correctly covers the previously-unverified DoD scenario, and the suite passes deterministically under complete strict-concurrency checking. The single remaining item is an optional cosmetic nit (test seams compiled into the module), which does not block.

REVIEW_PASS
