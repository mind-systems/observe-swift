# Code Review: 08 — Carrier-agnostic propagation (`inject`/`extract`) (review 1)

**Plan:** `.ai-factory/plans/08-carrier-agnostic-propagation.md`
**Files reviewed (in full):** `Sources/Observe/Context/Carrier.swift`, `Sources/Observe/Context/Propagation.swift`, `Tests/ObserveTests/PropagationTests.swift` — plus the task-05/06 symbols they reuse (`TraceContext`, `getActiveContext`, `runWithContext`, `hex16`).
**Risk Level:** 🟢 Low

## Verification performed

- `swift build --build-tests -Xswiftc -strict-concurrency=complete` with all three files force-recompiled — clean, no warnings/errors. (Confirms the `Substring == "00"` / `Int(Substring, radix:)` / `inout some Carrier` usages all type-check.)
- `swift test --filter PropagationTests` — all **9** tests pass.
- `swift test` (full suite) — **56/56 pass**, no regressions.

## Correctness assessment — production code

- **`Carrier` / `DictionaryCarrier`** match the plan: `get` + `mutating set`, `private(set) var storage` readable for inspection. Internal, no imports.
- **`inject`** no-ops when `getActiveContext()` is `nil`; otherwise writes `"00-<traceId>-<spanId>-<flagsHex>"` with `flagsHex = String(hex16(UInt64(ctx.traceFlags & 0xff)).suffix(2))` — masked to a byte, 2-char zero-padded lowercase. Verified for `1→"01"`, `0→"00"`, `255→"ff"`.
- **`extract`** is correct and defensive:
  - `split(separator: "-", omittingEmptySubsequences: false)` + exact `count == 4` — the critical line; empty fields are preserved and rejected (`"00--<spanId>-01"` → `nil`).
  - version `== "00"`; `traceId` 32 lowercase-hex & not-all-zero; `spanId` 16 lowercase-hex & not-all-zero; `flags` exactly 2 lowercase-hex; `Int(flags, radix:16)` parsed only after the alphabet check (so uppercase/sign inputs are rejected before parsing). Every failure path returns `nil`; nothing throws.
  - `isLowerHex` validates length + the `0123456789abcdef` alphabet — correctly stricter than `Int(_:radix:16)` alone.
- **Security:** parsing untrusted `traceparent` is pure bounded string validation — no regex/ReDoS, no allocation blow-up, the single force-unwrap is guarded. No issues.
- **Architecture:** all symbols `internal` in `Context/`, no transport/Foundation dependency — matches decision #1 (public surfacing deferred to the public-API task) and the no-deps rule.

## Correctness assessment — tests

Covers the DoD and the tricky paths: exact inject format; flags zero-padding (0/255); inject no-op without context; inject→extract round-trip; the host extract→`runWithContext` bind pattern; carrier-agnosticism via a second reference-type `MetadataCarrier`; and a thorough malformed-input table (arity 3/5, version 01/ff, traceId 31/33, spanId 15/17, non-hex `g`, uppercase trace/span, empty field, all-zero trace/span, flags 1-char and non-hex). All assert `nil` without throwing. Assertions are correct.

## Observations (non-blocking)

1. **(Advisory — host integration) HTTP header case-insensitivity is the adapter's job.** `extract` looks up exactly `"traceparent"`; `DictionaryCarrier` is exact-match. HTTP header names are case-insensitive, so a real inbound header arriving as `Traceparent`/`TRACEPARENT` would be missed unless the broker's HTTP-header `Carrier` adapter lowercases keys. This is correctly documented as a host responsibility (decision #7), but it is a real correctness requirement for the broker wiring — flag it for the task-09 host integration so inbound continuation isn't silently dropped. (gRPC metadata keys are already lowercase by spec, so that side is fine.)

2. **(Advisory — forward-compat) Version `00`-only parsing drops future W3C versions.** W3C Trace Context recommends *lenient* forward parsing (an unknown version with a valid-looking prefix should still yield the first 4 fields). The implementation rejects any non-`00` version (and any extra fields) → `nil`, so a future `01-…` traceparent would break trace continuity and fall back to a fresh root. This is a deliberate, documented decision (#4) and is safe today (no version > `00` exists), degrading to a new root rather than misparsing. Revisit only if/when W3C v01 ships.

3. **(Nit — coverage) `inject` into a reference-type carrier via `inout` is not directly exercised.** The `mutating set`-satisfied-by-a-class path is covered via a direct `meta.set(...)`, and `extract(from: meta)` is tested, but no test calls `inject(into: &meta)` on the class carrier. The path compiles and works; just an untested combination. Optional to add.

## Verdict

The propagation layer is correct and faithful to the spec: a no-op-safe `inject` emitting a well-formed lowercase `traceparent`, and a strict, never-throwing `extract` that round-trips its own output and rejects every malformed shape. Builds clean under complete strict-concurrency checking; all tests pass with no regressions. The observations are forward-looking advisories (host case-folding, W3C version leniency) and one optional test-coverage nit — none are defects in this slice.

REVIEW_PASS
