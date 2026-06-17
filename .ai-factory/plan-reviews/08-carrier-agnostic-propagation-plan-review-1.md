# Plan Review: Carrier-agnostic propagation (`inject`/`extract`)

**Plan:** `.ai-factory/plans/08-carrier-agnostic-propagation.md`
**Risk Level:** 🟢 Low

## Scope Reviewed
- Plan intent vs. roadmap task "Carrier-agnostic propagation" (Spec note 07).
- All claimed in-module dependencies (`TraceContext`, `getActiveContext`/`runWithContext`, `hex16`).
- Architecture/dependency-rule alignment.
- Swift-level correctness of the proposed parser/formatter (verified against Apple Swift 6.2.1).

## Context Gates
- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. New files live in `Context/` and reference only symbols already in `Context/` (`getActiveContext`, `runWithContext`, `TraceContext`, `hex16`) — no cross-layer dependency. The decision to keep `Carrier`/`DictionaryCarrier`/`inject`/`extract` `internal` and defer the public surface honors the rule "nothing outside `Public/` exposes symbols." Consistent with how task 06 left `withSpan` internal.
- **Rules (`.ai-factory/RULES.md`):** Not present — WARN (no project rules file to enforce; non-blocking).
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS. The plan maps cleanly to the unchecked "Carrier-agnostic propagation" task and satisfies its DoD (round-trip over `DictionaryCarrier`; malformed → `nil` without throwing; same value across two carrier types). The deferred-public decision correctly lines up with the next roadmap task "Public API: `init` + `log`" (Spec note 08).
- **Skill-context (`aif-review/SKILL.md`):** Not present — no project-specific review overrides to apply.

## Verification Performed
Confirmed against the actual source and a live Swift compiler:
- `TraceContext(traceId:spanId:traceFlags:)` exists, `Sendable, Equatable`, `traceFlags: Int` — memberwise init is `internal`, callable as the plan assumes. ✓
- `getActiveContext() -> TraceContext?` and both sync + async `runWithContext` overloads exist and are `internal`; the tests' use of the **sync** overload is valid. ✓
- `hex16(_:) -> String` exists, returns 16 lowercase hex chars. The flags expression `String(hex16(UInt64(ctx.traceFlags & 0xff)).suffix(2))` was run: `0 → "00"`, `1 → "01"`, `255 → "ff"`. ✓
- `split(separator: "-", omittingEmptySubsequences: false)` selects the `Character` overload and yields the expected arity (5-field/empty-field strings rejected by `== 4`). ✓
- `isLowerHex` via `allSatisfy { "0123456789abcdef".contains($0) }` correctly rejects uppercase and non-hex; all APIs used are pure stdlib, so the "no Foundation import" claim holds. ✓
- The all-zero check `parts[1] != String(repeating: "0", count: 32)` (Substring vs String, heterogeneous) **does compile** in Swift 6.2 — no issue. ✓

## Critical Issues
None.

## Observations (non-blocking)

1. **`extract` flags unwrap is `Int?` in the pseudocode (Task 2 / decision #5).**
   `flagsInt = Int(parts[3], radix: 16)` returns `Int?` (verified: `Optional(1)`), but it is passed directly to `traceFlags: Int`. The implementer must unwrap it. Since validation already guarantees exactly 2 lowercase-hex chars, the clean form is:
   ```swift
   guard let flagsInt = Int(parts[3], radix: 16) else { return nil }
   ```
   This matches decision #5's "never throw → `nil`" contract. Trivial; flagging only because the plan's inline snippet would not compile as written.

2. **Plan-file number vs. internal task references.** The file is `08-carrier-agnostic-propagation.md`, but this is roadmap Spec note **07**; the plan's "task 05/06/08" references use the *spec-note* numbering (05 = ambient context, 06 = correlation core, 08 = Public API init+log). The references are internally consistent and correct — just be aware the filename prefix and the note number differ (there is no `07-*` plan file). No action required.

## Positive Notes
- Decision #2 (`omittingEmptySubsequences: false`) is the right, easy-to-miss call — without it `"00--<spanId>-01"` parses to 3 parts and can slip past an arity check. Correctly identified as the single most error-prone line.
- Decision #3 (lowercase-hex-alphabet validation instead of trusting `Int(_, radix:16)`) correctly avoids accepting uppercase / `+`/`-` sign prefixes.
- Carrier shape (`mutating set` + `inout some Carrier`) is sound for both value-type (`DictionaryCarrier`) and reference-type (gRPC-metadata-like) carriers; a `final class` satisfies a `mutating` requirement with a non-mutating method and passes through `inout` fine.
- Test matrix is thorough and behavioral: exact inject format, flags edge values (0/1/255), no-op-without-context, round-trip, host-binding pattern, second carrier type, and a comprehensive malformed table (arity, version, lengths, uppercase, empty field, all-zero ids, bad flags). Directly covers the DoD.
- Keeping the layer `internal` and explicitly flagging that the spec note's `public` is *consciously narrowed* (not silently dropped) is exactly the right way to avoid forcing `TraceContext`/`runWithContext` public mid-milestone.

PLAN_REVIEW_PASS
