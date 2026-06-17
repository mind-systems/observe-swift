# Code Review #3: `Logger.append` sink adapter (plan 10 / note 09)

**Scope reviewed:** `git diff HEAD` — product changes are `docs/broker-integration.md` (new, 74 lines) and the Documentation-index row in `CLAUDE.md`. Remaining staged files are planning/review artifacts. No `Sources/` code changed; the only executable artifact is the Swift snippet the broker copies.

**Risk Level:** 🟢 Pass — documentation only; all findings from reviews #1 and #2 are resolved and the revised snippet is correct.

## Status of prior findings

- **Review-1 Finding 1 (semaphore bridge / plan deviation) — RESOLVED.** `shutdownAsync` is the primary hook; the semaphore bridge is now the sync fallback.
- **Review-1 Finding 2 (overstated drain guarantee) — RESOLVED.** Line 47 scopes the guarantee to records already buffered, excluding in-flight hand-offs.
- **Review-2 Finding 1 (sync-vs-async keyed to wrong axis) — RESOLVED.** The handler now implements **both** `shutdownAsync` and sync `shutdown` (lines 53-63), and line 66 reframes the distinction correctly around the shutdown *path*: `shutdownAsync` fires on the async entrypoint (`try await app.execute()`), sync `shutdown` on `app.shutdown()`, "implementing both covers either path."

## Verification of the revised shutdown snippet

- **Vapor default semantics (line 66) are accurate.** `LifecycleHandler`'s default `shutdownAsync(_:)` delegates to the sync `shutdown(_:)`; there is no async-from-sync default, so a `shutdownAsync`-only handler would hit the empty default `shutdown` on the synchronous path and skip the flush. Implementing both is the correct belt-and-suspenders fix.
- **No double-flush.** Vapor invokes exactly one hook per shutdown path, so `Observe.shutdown()` runs once. Even if both somehow ran, `Observe.shutdown()` is idempotent — `Batcher.shutdown()` is documented safe to call more than once (`Batcher.swift:77-84`) and `ObserveState.clear()` is a no-op after the first.
- **Semaphore-bridge safety claim holds.** The sync `shutdown(_:)` is invoked from Vapor's synchronous `app.shutdown()` on the main (non-cooperative) thread, so `sema.wait()` cannot starve the cooperative pool that the spawned `Task` needs to progress. The "non-cooperative thread" justification in the doc is correct.
- **Signatures match Vapor.** `func shutdownAsync(_ app: Application) async` and `func shutdown(_ app: Application)` match the protocol requirements (the `_` external label with a free internal name is fine). The zero-stored-property `LoggerShutdownHandler` struct is implicitly `Sendable`, satisfying `LifecycleHandler: Sendable`.

## Re-verification against the SDK source (unchanged)

- `Observe.log` synchronous / non-throwing → `nonisolated func enqueue` fire-and-forget (`Logging.swift:16`, `Batcher.swift:59-61`). ✅
- Bounded drop-oldest eviction (`Batcher.swift:105-107`). ✅
- Second `Observe.start` → no-op + `onError(alreadyInitialized)` (`Runtime.swift:63-66`). ✅
- `Observe.shutdown()` drains, awaits final export, resets to pre-init (`Logging.swift:58-61`, `Batcher.swift:78-84`). ✅
- Endpoint `http://localhost:3100/otlp/v1/logs` matches the live-smoke target; `CLAUDE.md` doc-index row points to the correct path. ✅

## Summary

The guide is accurate against both the SDK source and Vapor's `LifecycleHandler` semantics. All findings from the two prior reviews are addressed, no new issues were introduced, and there are no SDK code changes, migrations, type mismatches, or race conditions to flag. No security or data-integrity concerns.

REVIEW_PASS
