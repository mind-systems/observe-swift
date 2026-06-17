# Plan Review: 02 — Record model + level mapping + resource builder

**Plan:** `.ai-factory/plans/02-record-model-level-mapping-resource-builder.md`
**Files Reviewed:** plan + note 02, ARCHITECTURE.md, contract (`golden-record.json`, `fixtures/service-start.json`, `levels.json`, `contract/CLAUDE.md`), `Package.swift`, `Sources/Observe/Public/Observe.swift`, existing `Tests/ObserveTests/ObserveTests.swift`, repo state
**Risk Level:** 🟡 Medium — one compile-blocking gap in the test tasks; the model design itself is sound.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. All new types land in `Sources/Observe/Model/` and stay `internal`, honoring `Model/ → nothing internal` and "only `Public/` exposes symbols." Foundation-only (`UUID`) respects the dependency rule. No boundary violation.
- **Rules (`.ai-factory/rules/base.md`):** PASS. Foundation-only core, no third-party deps, no `print`/`os_log` (pure data layer). No `RULES.md` present (optional → WARN, non-blocking).
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS. Faithful decomposition of the Foundation → "Record model + level mapping + resource builder" task; done-conditions from note 02 reproduced (levels table, three resource attrs, string-vs-number encoding, level-first attribute order).
- **Skill-context (`aif-review/SKILL.md`):** absent → no project overrides to apply.

## Critical Issues

**1. Test tasks 5 & 6 will not compile — `@testable import Observe` is required but not specified.**
The plan deliberately keeps every new type `internal` (Task 1–4, reaffirmed in Task 7: "Confirm no type outside `Public/` is `public`"). But Tasks 5 and 6 place tests in `Tests/ObserveTests/` and exercise `Level`, `AnyValue`, `KeyValue`, `Resource` + builder, `LogRecord`, the attribute helper, and `InstrumentationScope` — all `internal`. The existing `Tests/ObserveTests/ObserveTests.swift` uses a plain `import Observe`, and grep confirms `@testable` appears nowhere in the test tree. A plain `import Observe` cannot see internal symbols, so `swift test` (Task 7) fails to compile.
Fix: Tasks 5 and 6 must state that the new test files use `@testable import Observe` (not `import Observe`). Worth a one-line note in Task 7's check as well. This is the single highest-impact gap — without it the milestone's done-condition (tests green) cannot be met.

## Minor Issues / Notes

- **Note 02 vs. plan on `Level` visibility (resolved correctly — flagging for the implementer).** Note 02's recommended signature reads `public enum Level: String`. The plan correctly downgrades it to `internal` to satisfy the architecture constraint. The plan is right; just be aware the implementer should follow the plan, not the note's `public`.

- **`AnyValue.double` `Equatable` round-trip.** Task 6 asserts round-trip equality for each `AnyValue` case. For `.double`, choose a test value with an exact IEEE-754 / JSON representation (e.g. `1.5`, `0.0`) to avoid a flaky precision mismatch on encode→decode. `.int`/`.string`/`.bool` are exact and fine. Non-blocking, but pick the literal deliberately.

- **`JSONSerialization` type assertions — bool vs. number.** Task 6 distinguishes "String vs. number." Note that `JSONSerialization` decodes both numbers and booleans to `NSNumber` on Apple platforms, so test the discriminator that actually matters: `timeUnixNano`/`observedTimeUnixNano` come back as `String` (not `NSNumber`), while `severityNumber`/`flags` come back as `NSNumber` (not `String`). The plan's wording already targets this; just don't try to separate bool from int via the Obj-C bridge.

- **Field declaration order is cosmetically out of step with the fixtures (correctly handled).** In `golden-record.json`, `body` precedes `attributes`; in `service-start.json`, `eventName` precedes `body`. Struct field order won't match both, but the plan correctly relies on `JSONSerialization`-of-decoded-structure comparison (never byte/key-order comparison), so this is a non-issue. Carried here only so the implementer doesn't "fix" field order chasing the fixtures.

- **`service.start` attribute shape is out of scope (correct), but verify the helper accommodates it.** The `service-start.json` fixture's `attributes` are `level` first, then `event.name`. The plan's `static func attributes(level:extra:)` with `extra: [KeyValue]` cleanly supports passing `event.name` as an extra in Task 08. Good — no change needed; noting that the helper signature was chosen with the marker case in mind.

## Verified Assumptions

- **Grounding facts match the contract @ v0.1.2.** Envelope tree, camelCase keys, verbatim `scope {name:"observe", version:"0.1.0"}`, resource attribute order (`project`, `service.name`, `service.instance.id`), the level table (trace→1/TRACE … fatal→21/FATAL), and the string-vs-number split all check out against `golden-record.json`, `fixtures/service-start.json`, and `levels.json`. WATCH-POINT #1 (timestamps + `intValue` as decimal strings; `severityNumber`/`flags` as numbers) is faithfully reflected in the chosen Swift field types.
- **Optional omission via synthesized `Codable`.** Swift's synthesized encoder uses `encodeIfPresent` for optionals, so `nil` `traceId`/`spanId`/`flags`/`eventName` are omitted — exactly matching the `service.start` fixture (no trace/span/flags, has `eventName`) and the golden record (has trace/span/flags, no `eventName`). Correct.
- **`UUID().uuidString` is the right instance-id source.** Foundation-only, no Swift-Crypto (WATCH-POINT #2). `service.instance.id` value format in the fixtures is a standard lowercase UUID string, which `UUID().uuidString` produces (uppercase hex per Foundation — see below).
- **File paths are valid.** `Sources/Observe/Model/` exists (currently a `.gitkeep`); test target `ObserveTests` at `Tests/ObserveTests/` is the correct home for the new test files.
- **Force-unwrap of the severity table is safe and warning-free.** The dictionary literal is exhaustive over the enum, and a `CaseIterable`-driven test (Task 5) guards regressions; `swift build` produces no warning for this.

## One thing to double-check during implementation (not blocking)

- **`UUID().uuidString` casing.** Foundation returns uppercase hex (e.g. `E621E1F8-...`), while the fixture id is lowercase. The contract treats the instance id as an opaque UUID string, and Task 6 only asserts `UUID(uuidString:) != nil` (case-insensitive) — so this passes. But if the later golden-diff/conformance work (task 10) ever pins lowercase, normalize with `.lowercased()` then. No action needed in this milestone; noted so it isn't a surprise later.

## Positive Notes

- The number-vs-string encoding risk is correctly identified as the central hazard and addressed structurally (declared field types), not by post-hoc string munging.
- Test strategy is right: re-parse with `JSONSerialization` and assert JSON value *types* and *array order*, explicitly avoiding byte/key-order comparison — the correct way to test `Codable` output that doesn't preserve key order.
- Scope discipline is clean: no transport/batching/`init`/`log` leakage; `service.start` assembly correctly deferred to task 08; the attribute helper is the minimal model-layer guarantee for "level-first."
- Dependency hygiene (Foundation-only, all `internal`) and the explicit "no runtime read of `levels.json`" decision align with the architecture and the contract's "table is the typed source" intent.

---

Resolve Critical Issue #1 (add `@testable import Observe` to Tasks 5 & 6) and the plan is ready to implement. The remaining items are non-blocking implementer guidance.
