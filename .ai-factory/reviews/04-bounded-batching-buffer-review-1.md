# Code Review: 04 — Bounded batching buffer (review 1)

**Plan:** `.ai-factory/plans/04-bounded-batching-buffer.md`
**Files reviewed (in full):** `Sources/Observe/Export/Batcher.swift`, `Sources/Observe/Export/BatcherConfig.swift`, `Tests/ObserveTests/BatcherTests.swift` — plus the surrounding Model/Export types they depend on.
**Risk Level:** 🟡 Medium — production actor is correct and all tests pass, but the test gate is non-functional, so a DoD-relevant scenario ("shutdown drains the *in-flight* export") is not actually exercised.

## Verification performed

- `swift build -Xswiftc -strict-concurrency=complete` — clean, no warnings.
- `swift build --build-tests -Xswiftc -strict-concurrency=complete` — clean, no warnings.
- `swift test` — **24/24 pass**, including all 6 `BatcherTests` (fastest 0.002s, slowest 0.105s; no flakiness observed in this run).

## Production code assessment (Batcher.swift, BatcherConfig.swift) — correct

- **Reentrancy invariant is implemented as designed.** `runDrain()` pops `let batch = Array(buffer.prefix(maxBatch))` and `removeFirst` **before** `await exporter.export(body)`, so a reentrant call sees the shrunken buffer. The single-`exportTask` guard plus the await-free `buffer.isEmpty` check → `exportTask = nil` region closes the lost-wakeup window. Verified by reasoning through the interleavings; no double-send and no stranded record.
- **Drop-oldest is exact.** `append` trims with `removeFirst(buffer.count - config.maxQueue)` after appending, retaining exactly the newest `maxQueue`. Confirmed by `testDropOldestKeepsNewestDeterministicPath` (ids 16–20 survive).
- **flush()/shutdown()** correctly start-or-join the single drain and `await exportTask?.value`. `shutdown()` sets `isShutdown` (drops later appends), cancels the timer, and is idempotent. The `flush()` doc comment accurately states it is not a barrier against not-yet-run `enqueue` hand-offs.
- **enqueue** is `nonisolated`, non-throwing, fire-and-forget. `BatcherConfig` has the hand-written `public init` with defaults as specified.

## Findings

### 1. (Medium — test) `SpyExporter`'s gate is dead logic; the "export in-flight" scenario is never actually exercised

`SpyExporter.export(_:)` suspends only when `gate != nil`:
```swift
func export(_ body: Data) async {
    if gate != nil { await withCheckedContinuation { gate = continuation } }
    bodies.append(body)
}
```
But `armGate()` sets `gate = nil` (and flips an unrelated `isGated = true` that `export` never reads):
```swift
func armGate() {
    gate = nil          // <-- gate stays nil
    isGated = true      // <-- never read in export()
}
```
Because `gate` starts `nil`, `armGate()` leaves it `nil`, and the only assignment of a real continuation lives *inside* the `if gate != nil` branch, that branch is **never entered**. `armGate()` therefore does nothing — `export` always appends immediately and never holds in-flight.

Why the tests still pass: `testDropOldestBoundFireAndForget` and `testDropOldestKeepsNewestDeterministicPath` actually prevent draining via `maxBatch: 1000` + `interval: .seconds(600)`, not via the gate. So they pass, but **not for the reason the comments claim** ("Gate the exporter so nothing drains").

Impact: the plan's stated purpose for the gate — "pin one export 'in flight' to exercise reentrancy/shutdown" — is unmet. In particular, `testShutdownDrains` uses the non-gated path, so the export completes instantly and there is **never a real in-flight export when `shutdown()` is called**. The milestone DoD item *"shutdown drains the in-flight export"* is thus not genuinely verified (the production code does handle it correctly — this is a test-coverage gap, not a production defect).
- **Fix:** make the gate real — gate on the flag and store the continuation unconditionally when gated:
  ```swift
  func export(_ body: Data) async {
      if isGated { await withCheckedContinuation { heldContinuation = $0 } }
      bodies.append(body)
  }
  ```
  Then add an assertion that exercises the in-flight path: arm the gate, enqueue enough to start a drain, assert the record is mid-export (not yet in `bodies`), call `shutdown()` in a child task, release the gate, and assert `shutdown()` returned only after the in-flight export completed.

### 2. (Low — test) `GatedSpyExporter` is unused dead code with a latent continuation hazard

The "revised, cleaner" `GatedSpyExporter` (lines 250–279) is never instantiated anywhere (confirmed by grep). Beyond being dead code, if it were used it has a real bug: a second `export` call while gated overwrites `heldContinuation`, leaking the first continuation (never resumed → that export hangs forever, and `withCheckedContinuation` would emit a leak warning).
- **Fix:** delete `GatedSpyExporter` and consolidate on a single, correctly-gated `SpyExporter` (finding 1). If kept, guard against concurrent gated exports (e.g. a waiter queue or an assertion that only one export is gated at a time).

### 3. (Low — production) Deferred timer start opens a narrow init/shutdown race

`init` starts the timer indirectly:
```swift
init(...) { ...; Task { await self.startTimer() } }
private func startTimer() { timerTask = Task { [weak self] in await self?.runTimer() } }
```
If `shutdown()` runs **before** the deferred `startTimer()` Task executes, `shutdown` cancels a still-`nil` `timerTask`, and `startTimer()` then runs afterward and installs a fresh, never-cancelled timer. That timer holds `self` strongly and fires `scheduleDrain()` every `interval` forever (appends are dropped, so each is a no-op) — a leak + periodic wasted wakeups. Not reachable in the intended process-singleton usage (init at startup, shutdown at exit), and not hit by the tests (they `await enqueueForTest` first, giving the init Task time to run), but it is a latent correctness bug.
- **Fix:** start the timer synchronously in `init` — `timerTask = Task { [weak self] in await self?.runTimer() }` directly. Assigning the actor-isolated stored `timerTask` inside `init` is permitted (init has full access to stored properties), so the deferral via `Task { await self.startTimer() }` — and the race it introduces — is unnecessary. (The code comment justifying the deferral is mistaken on this point.)

### 4. (Nit — test seams ship in the module) `enqueueForTest`/`bufferedCount`

Both are `internal` (correct for `@testable` access) but compile into the production library unconditionally. Harmless (not public API), but consider `#if DEBUG` / a clearly test-only marker so they aren't mistaken for production entry points.

## Positive notes

- The reentrancy/single-in-flight design is faithfully implemented and the protective doc comment from the plan is present.
- Drop-oldest trim is exact and deterministically tested via the awaited `enqueueForTest` seam; the fire-and-forget path correctly asserts count-only.
- `flush()`/`shutdown()` semantics and idempotency match the plan, and the `flush()` non-barrier caveat is documented on the method.
- Tests correctly use bounded polling (`waitUntil`) for the fire-and-forget assertions rather than a bare `await flush()`.

## Verdict

The production `Batcher`/`BatcherConfig` are correct, build clean under complete strict-concurrency checking, and pass all behavioral tests. However finding 1 means the test suite does **not** actually exercise an in-flight export during `shutdown()` (a DoD scenario), because the spy's gate is non-functional; findings 2–4 are dead code / a latent race / a nit. Address finding 1 (make the gate real and add the in-flight-shutdown assertion) and finding 3 (start the timer synchronously) before this is considered done.
