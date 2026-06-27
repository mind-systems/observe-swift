# Code Review: 14-init-add-headers-param

**Scope:** `git diff HEAD` — 3 source files (`URLSessionExporter.swift`, `InitOptions.swift`, `Runtime.swift`) plus plan/note artifacts.
**Risk Level:** 🟢 Low

## Summary

The implementation matches the plan precisely and is correct. The custom-headers
feature is plumbed through all three layers (`InitOptions` → `Observe.start` →
`URLSessionExporter`) with backward-compatible `[:]` defaults at each layer. No
bugs, security issues, or correctness problems found.

## Verification

### `URLSessionExporter.swift`
- `headers` stored as `private let`, assigned in `init`. Default `[:]` preserves
  the existing two-arg call shape. ✅
- In `export(_:)`, custom headers are applied via a loop **before** the
  `Content-Type` line, and `Content-Type` is set last. HTTP header field names are
  case-insensitive and `URLRequest.setValue(_:forHTTPHeaderField:)` overwrites by
  field name, so a custom `Content-Type` (any casing) cannot win — the override
  guard genuinely holds. ✅
- Dictionary iteration order is non-deterministic, but since all custom keys are
  distinct from each other, order among them is irrelevant; only the trailing
  `Content-Type` matters, and it is unconditionally last. ✅
- `@unchecked Sendable` remains sound: `[String: String]` is `Sendable`; the added
  stored property does not weaken the existing reasoning. ✅

### `InitOptions.swift`
- `headers` added as `public var` between `batch` and `onError`; same position in
  the memberwise init. `onError` stays last for trailing-closure ergonomics. ✅
- All parameters defaulted, so every existing call site continues to compile —
  source-compatible. ✅
- `InitOptions: Sendable` conformance still holds (`[String: String]` is `Sendable`). ✅

### `Runtime.swift`
- The only `URLSessionExporter(...)` construction site (the `options.exporter ?? …`
  fallback) now forwards `options.headers`. The `??` precedence is untouched, so a
  host-injected `exporter` still bypasses `headers` and owns its own auth via the
  `Exporter` seam — matching the documented behavior in the `InitOptions.headers`
  doc comment. ✅

## Runtime / Correctness Checks
- No type mismatches, no force-unwraps, no concurrency hazards introduced.
- Never-break-the-host invariant preserved: `export` still swallows errors; the
  header loop cannot throw.
- Attribute-discipline policy is not affected — it governs log-record attributes,
  not transport headers, so adding `Authorization` as a header is in-bounds.
- Secrets: the exporter does not log request headers, so an `Authorization` value
  is not exposed; consistent with the plan's `Logging: minimal`.

## Notes (non-blocking)
- No automated test pins the `Content-Type` override guard or header delivery.
  This is consistent with the plan's `Testing: no` setting, but since the path is
  security-relevant (`Authorization: Basic …`), a single `URLProtocol`/mock-exporter
  test asserting "custom `Content-Type` does not win" would cheaply lock the guard
  against regression. Optional.

REVIEW_PASS
