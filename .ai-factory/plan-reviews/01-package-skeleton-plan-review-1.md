# Plan Review: 01 — Package skeleton

**Plan:** `.ai-factory/plans/01-package-skeleton.md`
**Files Reviewed:** plan + ARCHITECTURE.md, ROADMAP.md, note 01, rules/base.md, .gitignore, repo state, live contract tag check
**Risk Level:** 🟢 Low

## Context Gates

- **Architecture (`.ai-factory/ARCHITECTURE.md`):** PASS. The plan's `Sources/Observe/{Public,Model,Export,Context}/` layout matches the documented folder structure exactly. The "only `Public/` exposes symbols" rule and the single-module dependency hygiene (`Public/`→all, `Export/`/`Context/`→`Model/`, `Model/`→nothing) are correctly carried as review-enforced constraints rather than separate targets.
- **Rules (`.ai-factory/rules/base.md`):** PASS. Zero-dependency / Foundation-only core, public API in a single namespace, no `print`/`os_log` — all respected by the scaffold. No `RULES.md` present (optional file absent → WARN, non-blocking).
- **Roadmap (`.ai-factory/ROADMAP.md`):** PASS. The plan is a faithful decomposition of the Foundation → "Package skeleton" task. Done-conditions (`swift build` + empty `swift test` pass; only `Public/` public; submodule at `v0.1.2`) are reproduced verbatim in Task 5.
- **Skill-context (`aif-review/SKILL.md`):** absent → no project overrides to apply.

## Verified Assumptions

- **Contract tag `v0.1.2` exists.** `git ls-remote --tags https://github.com/mind-systems/observe-contract` confirms `refs/tags/v0.1.2` resolves (commit `c96fc71…`). Task 4 is actionable as written.
- **Linux remains buildable.** The plan's claim that a `platforms` entry (`.macOS(.v13)`/`.iOS(.v16)`) does not exclude Linux is correct — `platforms` only sets minimum deployment versions for the listed Apple platforms; SwiftPM builds Linux regardless. XCTest is available on Linux via swift-corelibs-xctest, so the test target builds there too.
- **`.gitkeep` placeholders will not trigger SwiftPM warnings.** SwiftPM ignores hidden (dot-prefixed) files in a target directory, so `.gitkeep` in `Model/`/`Export/`/`Context/` is silently skipped and won't surface as an "unhandled file / declare as resource" warning. This makes Task 5's "no warnings about missing sources" condition achievable. (Note for the implementer: this only holds because the placeholder is a dotfile — a non-dot placeholder like `KEEP.txt` *would* warn.)
- **`import Observe` is the correct consumer path.** Product name = target name = module name = `Observe`, so the test target's `import Observe` resolves to the library module. Locking this in now (Task 3) is the right call for later conformance tests.
- **`swift-tools-version:5.9` is safe** on the installed 6.2.1 toolchain (backward-compatible manifest) and gives broad consumer compatibility.

## Critical Issues

None. The plan is internally consistent, matches the architecture and roadmap, the contract tag is real, the file paths are correct, and the SwiftPM API usage is sound.

## Non-blocking Suggestions

- **Package name not stated explicitly.** Task 1 names the product and target `Observe` but doesn't spell out the `Package(name: "Observe", …)` field. It's clearly implied; just confirm the manifest uses `name: "Observe"` for consistency with the module.
- **Submodule checkout sequence is correct but order-sensitive.** Task 4's recipe (`git submodule add` → `cd contract && git fetch --tags && git checkout v0.1.2` → stage gitlink from root) is right. Implementer should confirm `git submodule status` shows the `v0.1.2` commit (`c96fc71…`, the peeled tag target) and that `.gitmodules` + the gitlink are both staged in Commit 2.
- **Commit timing.** Per the repo's git policy, the two commits in the Commit Plan should be created only with explicit permission at implement time — the plan correctly defers them to `/aif-implement`.

## Positive Notes

- Phasing and dependencies are clean: manifest first, then layout/tests/submodule in parallel, then a dedicated verification task — no task references a file an earlier task hasn't created.
- The plan explicitly scopes out model/exporter/context code (tasks 02+), preventing scope creep into the skeleton.
- The single-module rationale (note-13 re-export bug "structurally impossible") is correctly preserved as architectural intent, with the `@_exported import` escape hatch documented for any future core+public split.

PLAN_REVIEW_PASS
