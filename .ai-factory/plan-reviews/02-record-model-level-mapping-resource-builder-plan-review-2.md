# Plan Review 2: 02 — Record model + level mapping + resource builder

**Plan:** `.ai-factory/plans/02-record-model-level-mapping-resource-builder.md`
**Files Reviewed:** plan + note 02, `ARCHITECTURE.md`, contract @ `v0.1.2` (`golden-record.json`, `fixtures/service-start.json`, `levels.json`, `otlp-logging-contract.md`, `contract/CLAUDE.md`), `Package.swift`, `Sources/Observe/Public/Observe.swift`, `Tests/ObserveTests/ObserveTests.swift`, repo/submodule state
**Risk Level:** 🟢 Low — the one compile-blocking gap from review 1 is resolved; remaining items are non-blocking implementer guidance.

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. All new types land in `Sources/Observe/Model/` and stay `internal`, honoring `Model/ → nothing internal` and "❌ nothing outside `Public/` exposes symbols." Foundation-only (`UUID`) respects `Model/ → nothing internal` (Foundation is allowed; no third-party deps). No boundary violation.
- **Rules (`.ai-factory/rules/base.md`):** PASS. Foundation-only, no third-party deps, no transport/batching leakage. No `RULES.md` present (optional → WARN, non-blocking).
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS. Faithful decomposition of the "Record model + level mapping + resource builder" task; the note-02 done-conditions (level table, three resource attrs, string-vs-number encoding, level-first attribute order) are all reproduced and tested.
- **Skill-context (`aif-review/SKILL.md`):** confirmed absent (`.ai-factory/skill-context/` does not exist) → no project overrides to apply.

## Resolution of Review 1's Critical Issue

Review 1's sole blocker — Tasks 5 & 6 would not compile because the `internal` model types are invisible to a plain `import Observe` — is **fully resolved**:
- A dedicated "Test access" note (plan line 10) states every model type is `internal` so tests **must** use `@testable import Observe`, contrasting it with the existing `ObserveTests.swift`'s plain `import Observe`.
- Task 5 and Task 6 each independently restate `@testable import Observe` with the rationale.
- Task 7 explicitly checks that the new test files compile with `@testable import Observe`.

This was the only thing standing between the plan and a green `swift test`. No new blocking issues found in this iteration.

## Verified Against the Contract (@ v0.1.2)

Submodule confirmed pinned at `v0.1.2` (`git -C contract describe --tags` → `v0.1.2`), so the plan's grounding facts are checked against the actual frozen fixtures, not a drifting copy:

- **Envelope tree & camelCase keys** match `golden-record.json`: `resourceLogs[] → { resource{attributes[]}, scopeLogs[] → { scope, logRecords[] } }`. Synthesized `CodingKeys` from property names (`resourceLogs`/`scopeLogs`/`logRecords`) produce these keys correctly.
- **Scope verbatim** `{ "name": "observe", "version": "0.1.0" }` ✓.
- **Resource attribute order** `project`, `service.name`, `service.instance.id` ✓ (both fixtures).
- **String-vs-number split (WATCH-POINT #1):** `timeUnixNano`/`observedTimeUnixNano` as JSON strings, `severityNumber`/`flags` as JSON numbers, `AnyValue.intValue` as a decimal string — all confirmed against the golden record and the OTLP/JSON encoding rules in `otlp-logging-contract.md` §Wire. The plan addresses this structurally via declared field types (`String` timestamps, `Int`/`Int?` numbers, custom `AnyValue` encode), which is the correct approach.
- **Level table** trace→1/TRACE … fatal→21/FATAL matches `levels.json` exactly ✓.
- **Optional omission** via synthesized `encodeIfPresent`: `service-start.json` has no `traceId`/`spanId`/`flags` and adds `eventName`; `golden-record.json` has trace/span/flags and no `eventName`. The optional-field design reproduces both ✓.
- **`service.start` helper accommodation:** the `attributes(level:extra:)` helper cleanly carries the `event.name` attribute (fixture has `level` first, then `event.name`) for task 08 — the marker assembly itself is correctly deferred.

## Minor Issues / Notes (non-blocking)

- **`AnyValue` decode (`init(from:)`) is test-only.** The production path only encodes (serializes outbound); the custom `init(from:)` exists solely for the Task 6 round-trip assertions. Harmless and worth implementing as specified, but the implementer should not expect it on any production code path — don't over-engineer error handling beyond the `dataCorrupted` case the plan calls for.
- **`Equatable` synthesis with custom `Codable`.** `AnyValue` declares both a hand-written `Codable` and `Equatable`. This is fine — `Equatable` synthesis is independent of `Codable` and applies because all associated values (`String`/`Int64`/`Bool`/`Double`) are `Equatable`. No manual `==` needed.
- **`Level` as a dictionary key.** The `severity: [Level: …]` table requires `Level: Hashable`; a payload-less `String`-raw-value enum gets `Hashable` for free, so the table compiles without an explicit conformance. (Carried only so the implementer doesn't add a redundant `: Hashable`.)
- **`.double` round-trip literal** (already noted in the plan): pick an exactly-representable value (`1.5`, `0.0`) to keep encode→decode equality non-flaky. Plan line 82 already states this.
- **`JSONSerialization` bridges numbers and bools to `NSNumber`** (already noted in the plan, line 81): the discriminator that matters is `String` vs `NSNumber`; do not try to separate bool from int via the Obj-C bridge. Correctly captured.
- **UUID casing** (already noted, plan line 52): `UUID().uuidString` is uppercase; the fixture id is lowercase. Out of scope here (Task 6 only checks `UUID(uuidString:) != nil`, case-insensitive); normalize with `.lowercased()` only if task 10's golden diff ever pins lowercase. Correctly deferred.

## Positive Notes

- The central hazard (number-vs-string encoding) is identified and solved structurally via declared field types and a custom `AnyValue` encoder, not post-hoc string munging.
- Test strategy is correct: re-parse with `JSONSerialization` to assert JSON value *types* and *array order*, explicitly avoiding byte/key-order comparison — the right way to test `Codable` output that doesn't preserve key order.
- Scope discipline is clean: no transport/batching/`init`/`log` leakage; `service.start` assembly deferred to task 08; the attribute helper is the minimal model-layer guarantee for "level-first," with `extra:` chosen to carry `event.name` later.
- Dependency hygiene (Foundation-only, all `internal`) and the explicit "no runtime read of `levels.json`" decision align with both the architecture and the contract's "table is the typed source" intent.
- The plan visibly incorporated review 1's feedback (the `@testable` note, the double-literal note, the bool-vs-NSNumber clarification, and the UUID-casing deferral are all now baked into the task text), which is exactly what a second iteration should do.

---

All grounding facts verified against the v0.1.2 fixtures; the prior critical issue is resolved; no new blocking issues. The plan is ready to implement.

PLAN_REVIEW_PASS
