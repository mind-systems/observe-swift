# Code Review: `Logger.append` sink adapter (plan 10 / note 09)

**Scope reviewed:** `git diff HEAD` — the only product changes are `docs/broker-integration.md` (new) and the Documentation index row in `CLAUDE.md`. The remaining staged files are planning/review artifacts (`.ai-factory/plans/*`, `.ai-factory/plan-reviews/*`). No SDK source under `Sources/` was modified, so there are no migrations, type changes, or runtime SDK behavior changes to assess.

**Risk Level:** 🟡 Low–Medium — documentation only, but the guide ships a copy-paste Swift snippet the broker will run in its shutdown path. Findings are about that snippet's runtime behavior, not the SDK.

## Verification of the guide against the SDK source

Every behavioral claim in `docs/broker-integration.md` was checked at the source and holds:

- **"`Observe.log` … is not `async` and cannot `throw` … enqueues and returns promptly"** — confirmed: `Logging.swift:16` (`static func log(_:_:attrs:)`, synchronous, non-throwing) hands off to `Batcher.enqueue`, which is `nonisolated func enqueue` spawning a detached `Task` (`Batcher.swift:59-61`). Safe from inside `actor Logger`. ✅
- **"records buffer up to a configurable limit and excess records are dropped"** — matches the bounded drop-oldest in `append` (`Batcher.swift:105-107`). ✅
- **"A second call to `Observe.start` is a no-op — `onError` is notified with `alreadyInitialized`"** — matches `Runtime.swift:63-66`. ✅
- **Label set `project` / `service_name` / `level`, `svc` as attribute** — consistent with the attribute-discipline contract and `LogRecord.attributes(level:extra:)`; reserved `level` key handling lives at `Logging.swift:22-24`. ✅
- **`endpoint` `http://localhost:3100/otlp/v1/logs`** — matches the live-smoke target in ROADMAP. ✅
- **"`Observe.shutdown()` drains the buffer, awaits the final export, and resets the SDK to its pre-init state"** — matches `Logging.swift:58-61` → `Batcher.shutdown()` (`Batcher.swift:78-84`) + `ObserveState.clear()`. ✅

## Findings

### 1. [Medium] Shutdown snippet uses a semaphore bridge instead of Vapor's async hook — deadlock-prone and a deviation from the plan

`docs/broker-integration.md` ships:

```swift
struct LoggerShutdownHandler: LifecycleHandler {
    func shutdown(_ app: Application) {
        let sema = DispatchSemaphore(value: 0)
        Task { await Observe.shutdown(); sema.signal() }
        sema.wait()
    }
}
```

This blocks the calling thread on `sema.wait()` while an unstructured `Task` runs `Observe.shutdown()` on the cooperative executor. Two problems:

- **Plan deviation.** Plan Task 2 specifies *"`shutdownAsync` (with a sync `shutdown` fallback)"*. The shipped snippet implements **only** the sync `shutdown(_:)` with a semaphore and drops the async path. Vapor's `LifecycleHandler` provides `func shutdownAsync(_ application: Application) async`, which lets `await Observe.shutdown()` run directly with no semaphore. The async hook is strictly safer and is what the plan asked for.
- **Deadlock footgun.** The semaphore pattern only works when `shutdown(_:)` is invoked from a thread that is *not* part of the Swift concurrency cooperative pool (the common case: main thread during `app.shutdown()`). If it is ever called from a cooperative-pool thread on a low-core host, `sema.wait()` can starve the pool that the spawned `Task` needs to make progress → hang on exit. Since this is reference code the broker copies verbatim, prefer the form that removes the hazard.

**Recommendation:** make `shutdownAsync` the primary snippet:

```swift
struct LoggerShutdownHandler: LifecycleHandler {
    func shutdownAsync(_ app: Application) async {
        await Observe.shutdown()
    }
}
```

Keep the semaphore version only as an explicitly-labeled fallback for Vapor versions without the async hook, noting the "don't call from a cooperative thread" caveat.

### 2. [Low] "drain before the process exits" slightly overstates the guarantee for records logged in the final synchronous burst

The guide frames the handler as ensuring "buffered records drain before the process exits." Because `Observe.log` → `enqueue` is fire-and-forget (`Task { await self.append(record) }`, `Batcher.swift:60`), a record logged in the same synchronous beat immediately before `Observe.shutdown()` may not yet have been `append`ed when the drain runs — the Batcher's own doc-comment calls this out explicitly (`Batcher.swift:64-70`, `78`: `shutdown()` is "not a barrier against `enqueue` hand-off Tasks that have not yet executed"). In a graceful Vapor shutdown (handler runs after the last request completes, during a quiet period) this is almost always fine, so it is not a real-world data-loss bug — but the wording promises a hard guarantee the SDK does not strictly provide. Consider softening to "drains records already buffered" or adding one sentence noting that records enqueued in the same instant as shutdown may not be awaited. Non-blocking.

## Summary

The guide is accurate against the SDK and the integration model is sound. No SDK code changed; no security or data-integrity issues. The one substantive item is the shutdown snippet (Finding 1): it deviates from the plan's `shutdownAsync` instruction and ships the more deadlock-prone semaphore bridge as the sole form — worth switching the primary example to Vapor's async hook before the broker copies it. Finding 2 is a wording nuance.
