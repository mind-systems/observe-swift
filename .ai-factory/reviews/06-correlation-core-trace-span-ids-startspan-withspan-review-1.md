# Code Review: 06 — Correlation core (trace/span ids + `withSpan`) (review 1)

**Plan:** `.ai-factory/plans/06-correlation-core-trace-span-ids-startspan-withspan.md`
**Files reviewed (in full):** `Sources/Observe/Context/TraceID.swift`, `Sources/Observe/Context/Span.swift`, `Tests/ObserveTests/CorrelationTests.swift` — plus the task-05 `Ambient`/`TraceContext` they build on and `contract/golden-record.json`.
**Risk Level:** 🟢 Low

## Verification performed

- `swift build --build-tests -Xswiftc -strict-concurrency=complete` with all three files force-recompiled — clean, no warnings/errors. The `withSpan` `<T: Sendable>` / `@Sendable` constraints (required to delegate to task-05's `runWithContext`) compile, and the test closures capturing `self`/`outer` produce no Sendable diagnostics.
- `swift test --filter CorrelationTests` run **2×** — all **12** tests pass both runs.
- `swift test` (full suite) — **47/47 pass**, no regressions.

## Correctness assessment — production code

- **`hex16`** fills a 16-byte buffer high→low nibble over the `0123456789abcdef` alphabet, so it is always exactly 16 chars, zero-padded, lowercase by construction. The deterministic test (`hex16(1) == "0000000000000001"`, `hex16(0xff) == "00000000000000ff"`, `hex16(0) == "0000000000000000"`) pins the leading-zero behavior. This directly matches the contract, whose `spanId` `00f067aa0ba902b7` itself has leading zeros — the exact bug a naive `String(_, radix: 16)` would have produced. Correctly avoided.
- **`newTraceId`/`newSpanId`** draw `UInt64` words from `SystemRandomNumberGenerator` (stdlib CSPRNG; no Swift-Crypto, no Foundation, no `UUID()` — WATCH-POINT #2 respected) and retry while all-zero (`hi == 0 && lo == 0` for trace; `word == 0` for span), which is the correct W3C all-zero rejection for the full id width. Output widths are 32/16 hex.
- **`withSpan`** reads the active context, inherits `traceId`/`traceFlags` when present or mints a fresh `traceId` + defaults `traceFlags = 1` for a root, always mints a fresh `spanId`, builds a `TraceContext`, and delegates to `runWithContext` so the parent is restored on exit. `traceFlags = 1` matches `golden-record.json` `"flags": 1`, keeping the task-10 conformance record aligned. `@discardableResult` and the constraint set mirror `runWithContext`. The `name` parameter is documented as reserved (not recorded) and the `Task.detached` carve-out is documented on the function.
- **Architecture:** both files are `internal` and live in `Context/`, import nothing beyond the standard library, and add no dependencies — matching the plan and the no-new-deps rule.

## Correctness assessment — tests

Covers every DoD item: deterministic zero-padding; id length (1000 iters); lowercase-hex-only character-set check; never-all-zero; uniqueness (2000 iters); root span mints a valid trace with `traceFlags == 1` and restores `nil` after; nested span inherits `traceId`+`traceFlags`, forks `spanId`, and restores the parent on exit; and the `Task.detached` carve-out at the span layer. Assertions are correct and the nested test properly captures `outer` (a `Sendable` `TraceContext?`) into the inner `@Sendable` closure.

## Observations (non-blocking)

- The all-zero and uniqueness tests are probabilistic, but with 64/128-bit entropy the failure probability is astronomically negligible (~2⁻⁶⁴ per all-zero draw; birthday collisions across a few thousand 128-bit ids are vanishingly unlikely). Not a flakiness concern — passed cleanly across both runs. No action.
- `startSpan` is intentionally not implemented (plan decision #3 — deferred until span lifecycle/Tempo). This is a conscious narrowing of the roadmap's "startSpan/withSpan" vocabulary, documented in the plan; the public surface for `withSpan`/`startSpan` is task 08's concern. Noted, not a defect in this slice.

## Verdict

The correlation core is correct and faithful to the spec: CSPRNG-sourced, zero-padded, lowercase, never-all-zero ids of the right widths, and a `withSpan` that mints/inherits the trace context and restores the parent via the task-05 ambient layer — with the `traceFlags = 1` root default verified against the contract. Builds clean under complete strict-concurrency checking; all tests pass deterministically with no regressions. No bugs, security issues, or correctness problems found.

REVIEW_PASS
