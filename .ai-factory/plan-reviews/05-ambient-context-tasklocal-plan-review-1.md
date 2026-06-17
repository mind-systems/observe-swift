# Plan Review: 05 — Ambient context (`@TaskLocal`)

**Plan:** `.ai-factory/plans/05-ambient-context-tasklocal.md`
**Scope reviewed:** plan correctness vs. codebase, architecture, contract, and downstream tasks 06/07/08.
**Risk Level:** 🟢 Low

## Summary

The plan is technically sound and well-scoped. The `@TaskLocal` design, the `withValue` sync/async overload mirroring, the `Task.detached` carve-out, and the test matrix all match Swift semantics and the spec in `.ai-factory/notes/05-ambient-context-tasklocal.md`. Type naming (`TraceContext`), symbol names (`Ambient.current`, `getActiveContext`, `runWithContext`), and the internal-only visibility decision are consistent with what tasks 06 (`notes/06`), 07 (`notes/07`), and the ROADMAP expect to consume. File paths (`Sources/Observe/Context/`, `Tests/ObserveTests/`) match the actual tree; the `Context/` directory already exists (with a `.gitkeep`).

No blocking issues found.

## Context Gates

### Architecture (`.ai-factory/ARCHITECTURE.md`) — WARN
- `ARCHITECTURE.md` labels the Context-layer type **`SpanContext`** (folder note line 9 and dependency rule line 18: "Context/ → Model/ only (SpanContext type)"). The plan, the ROADMAP task entry, and notes 06/07 all use **`TraceContext`**. The plan's name is the correct/canonical one (it is what downstream tasks consume), so this is a doc-staleness issue in `ARCHITECTURE.md`, not a plan defect. **Recommendation:** update `ARCHITECTURE.md` to say `TraceContext` so the architecture doc stops naming a type that won't exist. Non-blocking.
- Dependency direction is honored: plan keeps `TraceContext` in `Context/` depending on nothing, which is within the allowed `Context/ → Model/` edge (decision #3 calls this out explicitly). ✅

### Rules (`.ai-factory/rules/base.md`) — PASS
- "`@TaskLocal` context stored in a dedicated file, not mixed with business logic" — satisfied (`Context/Ambient.swift`, `Context/TraceContext.swift`). ✅
- Naming conventions (PascalCase types, camelCase funcs) — satisfied. ✅

### Roadmap (`.ai-factory/ROADMAP.md`) — PASS
- Plan maps 1:1 to the "Ambient context — `@TaskLocal`" task, including the Done-when criteria and the `Task.detached` WATCH-POINT. ✅

## Findings

### Critical Issues
None.

### Minor / Non-blocking

1. **Test framework not stated explicitly (WARN).** The existing test suite (`LevelTests`, `BatcherTests`, etc.) uses **XCTest** (`import XCTest`, `final class … : XCTestCase`). Task 3 says only "Via `@testable import Observe`" and describes assertions generically. To stay consistent, the test file should use XCTest, and the async cases need `async` test methods (`func testFoo() async`). Worth pinning in the plan so the implementer doesn't introduce swift-testing.

2. **`async let v = getActiveContext()` may emit a no-await warning (cosmetic).** `getActiveContext()` is synchronous, so `async let v = getActiveContext()` still spawns a child task (and correctly tests inheritance), but the compiler may warn that no async operation occurs. Either accept the warning or insert a `Task.yield()` inside the child path. Does not affect correctness of the inheritance assertion.

3. **`.gitkeep` cleanup (trivial).** `Sources/Observe/Context/.gitkeep` exists as a placeholder; once the two real files land it is harmless but redundant. Optional to remove.

### Confirmations (assumptions verified)
- **`TaskLocal.withValue` overloads** — the plan wraps both the sync `operation: () throws -> R` and async `operation: () async throws -> R` overloads; overload resolution by closure async-ness (decision #4) is the correct mechanism. ✅
- **Strict-concurrency hedge is appropriate** — `Package.swift` is `swift-tools-version:5.9` with no Swift 6 language mode / strict-concurrency flags, so the `sending`-closure diagnostic the plan hedges against (Task 2 note) is unlikely to fire; the minimal-resolution instruction is a reasonable safety net without over-committing. ✅
- **Optional promotion** — `Ambient.current` is `TraceContext?` and `runWithContext` passes a non-optional `ctx`; promotion to `TraceContext?` is automatic. ✅
- **`Sendable`** — `TraceContext` is `String`/`String`/`Int`, trivially `Sendable`; `Optional<TraceContext>` satisfies the `@TaskLocal` value requirement. ✅
- **No migrations / no public-surface change** — all symbols `internal`; nothing touches `Public/Observe.swift` or the OTLP wire shape. Correct for this layer. ✅
- **Downstream fit** — `notes/06` calls `runWithContext(ctx, body)` and `getActiveContext()`; `notes/07` returns `TraceContext?` from `extract` and re-binds via `runWithContext`. The signatures this plan defines satisfy both. ✅

### Positive Notes
- The `Task.detached` non-inheritance carve-out is correctly identified, documented, and given a dedicated headline test — this is the single most error-prone aspect of `@TaskLocal` and the plan treats it as the WATCH-POINT.
- The plan correctly rejects carrying over the observe-js browser "sync + microtask" caveat, matching the contract's platform-native intent.
- Clean scope boundaries: id minting / `withSpan` deferred to 06, `inject`/`extract` to 07, log stamping to 08 — no scope bleed.
- Test matrix is behavioral and comprehensive (no-context, sync-visible, across-`await`, restore, `async let`, `TaskGroup`, `Task.detached`, nested restore, sync overload), matching the milestone DoD.

## Verdict

Solid plan. The only items are documentation/cosmetic (architecture doc naming drift, explicit XCTest mention) and none block implementation.

PLAN_REVIEW_PASS
