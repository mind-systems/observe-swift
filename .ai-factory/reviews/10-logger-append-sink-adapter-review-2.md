# Code Review #2: `Logger.append` sink adapter (plan 10 / note 09)

**Scope reviewed:** `git diff HEAD` — product changes are `docs/broker-integration.md` (new, 77 lines) and the Documentation-index row in `CLAUDE.md`. Remaining staged files are planning/review artifacts. No `Sources/` code changed, so there are no migrations, type changes, or SDK runtime behavior to assess. The only executable artifact is the Swift snippet the broker copies.

**Risk Level:** 🟢 Low — documentation only; the two findings from review-1 are resolved and one minor accuracy nuance remains.

## Status of review-1 findings

- **Finding 1 (semaphore shutdown bridge / plan deviation) — RESOLVED.** The guide now leads with `shutdownAsync(_:) async` calling `await Observe.shutdown()` directly (lines 51-58), and demotes the `DispatchSemaphore` version to an explicitly-labeled "Sync fallback … only use when shutdownAsync is unavailable" with the don't-call-from-a-cooperative-thread caveat (lines 60-69). Matches the plan's "`shutdownAsync` (with a sync `shutdown` fallback)" instruction.
- **Finding 2 (overstated drain guarantee) — RESOLVED.** Line 47 now states the guarantee "covers records already in the buffer, not in-flight hand-offs" and notes records enqueued in the same instant as shutdown may not yet be appended — consistent with the Batcher's own doc-comment (`Batcher.swift:64-70`).

## Re-verification against the SDK source

All behavioral claims still check out (source unchanged since review-1):

- `Observe.log` synchronous / non-throwing, hands off to `nonisolated func enqueue` (`Logging.swift:16`, `Batcher.swift:59-61`). ✅
- Bounded drop-oldest eviction (`Batcher.swift:105-107`). ✅
- Second `Observe.start` → no-op + `onError(alreadyInitialized)` (`Runtime.swift:63-66`). ✅
- `Observe.shutdown()` drains, awaits final export, resets to pre-init (`Logging.swift:58-61`, `Batcher.swift:78-84`). ✅
- Endpoint `http://localhost:3100/otlp/v1/logs` matches the live-smoke target. ✅
- `CLAUDE.md` doc-index row points to the correct path; consistent with the global "index lives in CLAUDE.md" rule. ✅

## Findings

### 1. [Low] `shutdownAsync`-only override is invoked only on Vapor's async shutdown path — the fallback framing is about the wrong axis

The guide presents the choice between `shutdownAsync` and the sync `shutdown` as a function of **Vapor version** — *"If the Vapor version in use predates the async hook, fall back to the sync form"* (line 60). That is not quite the determining factor. In current Vapor, `LifecycleHandler` provides default implementations for **both** hooks (the default `shutdownAsync` calls the sync `shutdown`, which itself defaults to a no-op). Which hook actually fires depends on **how the application shuts down**, not the Vapor version:

- App shut down via the async path (`app.asyncShutdown()` / async entrypoint such as `try await app.execute()`) → Vapor calls `shutdownAsync` → the override runs. ✅
- App shut down via the synchronous path (`app.shutdown()`) → Vapor calls the sync `shutdown`, which for a `shutdownAsync`-only handler is the **empty default** → `Observe.shutdown()` never runs and the buffer is **not** flushed. ⚠️

So a broker still booting through the synchronous `app.run()` / `app.shutdown()` path would silently get no flush despite registering the handler. Recommend reframing the fallback condition from "version predates the async hook" to the shutdown path actually in use — e.g. "if your app shuts down via the synchronous `app.shutdown()` path, override the sync `shutdown(_:)` instead (or in addition)." Implementing both methods is the safe belt-and-suspenders option. Non-blocking, but worth one sentence since the failure mode is silent.

## Summary

The guide is accurate against the SDK and both prior findings are properly addressed. No SDK code changed; no security or data-integrity issues. The one remaining item (Finding 1) is a documentation-accuracy nuance: the sync-vs-async fallback should be keyed to the broker's shutdown invocation path, not the Vapor version, to avoid a silent no-flush on the synchronous path. Optional to address.
