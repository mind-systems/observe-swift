# Plan: `Logger.append` sink adapter

## Context
Deliver the SDK-side integration contract that lets the tradeoxy broker ship its
`actor Logger`'s output over OTLP by adding a single line to its one sink,
`Logger.append(svc:msg:)`, plus a Vapor shutdown handler that flushes on exit —
with all ~168 call sites untouched.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Boundaries & assumptions (deliberate, not gaps)
- **The broker is a separate repo and is out of scope.** The one added sink line in
  `Sources/App/Managers/Logger.swift` and the registration of the shutdown handler
  land in the tradeoxy broker repo, not here (see note 09 "Out of scope"). This
  milestone delivers the SDK-side integration contract and a reference shutdown
  handler that the broker copies.
- **There is no plugin seam to code against (unlike observe-js).** observe-js ships a
  real `ObserveTransport` class because Winston exposes a `winston-transport` base
  class. The broker's custom `actor Logger` has no such interface, so the "adapter"
  is a single `Observe.log(.info, …)` call at the sink — there is no reusable
  transport class to build in this repo.
- **The SDK already provides every required guarantee.** `Observe.log` (note 08) is a
  non-blocking, never-throwing enqueue that is safe to call from inside an actor;
  `Observe.shutdown` (note 04) drains the in-flight export and flushes the buffer.
  No core code changes are needed — this milestone wires and documents them, and
  verifies the guarantees hold at the integration boundary.
- **`LoggerShutdownHandler` cannot live in the zero-dep core.** It is a Vapor
  `LifecycleHandler`, and Vapor is never a core dependency (ROADMAP baseline:
  pure-Swift, Foundation only). It ships as a copy-paste reference snippet in the
  integration guide, not as a compiled SDK target.
- **Conformance is verified by a separate milestone.** "records pass conformance" in
  the Done-when is covered by the Verification milestone (note 10); this plan does
  not duplicate that test.

## Tasks

### Phase 1: Integration guide

- [x] **Task 1: Author the broker integration guide**
  Files: `docs/broker-integration.md`
  Create the guide documenting the sink-adapter integration as the broker's single
  OTLP touch point. Cover, in behavior terms (not an API listing):
  - **Bootstrap:** call `Observe.start(InitOptions(project: "tradeoxy", service: "broker", endpoint: …))` once at process start, before any logging flows. Show the `InitOptions` fields that matter for the broker (`project`, `service`, `endpoint`, optional host-injected `exporter` for the Linux/Vapor `AsyncHTTPClient` watch-point, optional `onError`).
  - **The single sink edit:** inside `Logger.append(svc:msg:)` add exactly one line — `Observe.log(.info, msg, attrs: ["svc": svc])` — additive alongside whatever the host logger already does (console/file is the host's concern; the adapter only *adds* the OTLP sink). State plainly that the ~168 call sites do not change.
  - **Level-less → `info`:** the sink carries no level, so every record maps to `.info` per the contract host map; `svc` becomes a record **attribute**, not a new identifying label (attribute discipline — the identifying set stays `project`/`service`/`level`).
  - **Never break the host:** `Observe.log` enqueues and returns promptly, never throws back into `append`, never blocks the `actor Logger`, and degrades silently on any export fault. Explain that this is why the call is safe to make from inside the actor without awaiting.
  Match the language and style of the repo's existing docs (English; describe
  behavior, not code; no directory trees).

- [x] **Task 2: Add the `LoggerShutdownHandler` reference and shutdown wiring**
  Files: `docs/broker-integration.md`
  Extend the guide with a flush-on-shutdown section:
  - Provide a `LoggerShutdownHandler` reference snippet — a Vapor `LifecycleHandler`
    whose `shutdownAsync` (with a sync `shutdown` fallback) calls `await Observe.shutdown()`
    so buffered records drain before the process exits. Mark it clearly as broker-side
    code that depends on Vapor and therefore is not part of the zero-dep SDK.
  - Document where the broker registers it (e.g. `app.lifecycle.use(LoggerShutdownHandler())`)
    and state that no file logging is introduced — records leave only over OTLP.
  - Note the ordering requirement: `Observe.start` at bootstrap, handler registered
    so `Observe.shutdown` runs during graceful shutdown.

### Phase 2: SDK-side verification & index

- [x] **Task 3: Confirm the SDK guarantees the adapter relies on** (depends on Task 1)
  Files: `Sources/Observe/Public/Logging.swift`, `Sources/Observe/Public/Runtime.swift`
  Read-only verification — no behavior change expected. Confirm at the source that:
  `Observe.log` returns without `await` on the export path and cannot throw (pre-init
  drops the record, reserved `level` key is dropped via `onError`), so it is safe from
  inside `actor Logger`; and `Observe.shutdown` drains the batcher and clears state.
  If any guarantee is not actually met, fix it minimally here and note the deviation
  in the guide; otherwise record in the guide that the SDK already satisfies them.

- [x] **Task 4: Link the integration guide from the repo index** (depends on Task 1)
  Files: `CLAUDE.md`
  Add a short Documentation pointer to `docs/broker-integration.md` so the guide is
  discoverable (the documentation index belongs in CLAUDE.md, not a README). Keep it
  to a single concise entry; do not restructure the file.
