# Plan: Package skeleton

## Context
Stand up the pure-Swift SwiftPM package scaffold for the `Observe` SDK: one zero-dependency library target with the single-module `Public/Model/Export/Context/` layout, an empty `ObserveTests` XCTest target, and the `observe-contract` git submodule pinned to `v0.1.2` — so every later task drops into an established structure.

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Tasks

### Phase 1: Package manifest & module layout

- [x] **Task 1: Author `Package.swift`**
  Files: `Package.swift`
  Create the SwiftPM manifest with `// swift-tools-version:5.9`. Declare one library product **`Observe`** mapping to one library target **`Observe`** with **zero dependencies** (Foundation + Swift concurrency only). Add an **`ObserveTests`** `.testTarget` depending on `Observe`. Set `platforms` to macOS and iOS (e.g. `.macOS(.v13)`, `.iOS(.v16)`); do not restrict Linux — the package must remain buildable on Linux for the Vapor broker host (no `platforms` entry excludes Linux by default, so just ensure no Apple-only API leaks into the scaffold). No products beyond the single library; no plugins/codegen.

- [x] **Task 2: Create the single-module source layout with internal-folder placeholders** (depends on Task 1)
  Files: `Sources/Observe/Public/Observe.swift`, `Sources/Observe/Model/.gitkeep`, `Sources/Observe/Export/.gitkeep`, `Sources/Observe/Context/.gitkeep`
  Create the four internal folders under `Sources/Observe/` per `.ai-factory/ARCHITECTURE.md`: `Public/`, `Model/`, `Export/`, `Context/`. SwiftPM needs at least one `.swift` file to compile the target — add `Public/Observe.swift` containing a minimal placeholder that is the **only** public symbol (e.g. an empty `public enum Observe {}` namespace, or a single `public` marker). Everything outside `Public/` must be `internal` (default). Keep `Model/`, `Export/`, `Context/` as empty folders for now (track them with `.gitkeep` so the directory structure is committed); their real code lands in tasks 02+. Add no third-party imports anywhere.

- [x] **Task 3: Add the empty `ObserveTests` target** (depends on Task 1)
  Files: `Tests/ObserveTests/ObserveTests.swift`
  Create one XCTest file importing the SDK via **`import Observe`** (the consumer path) with a single trivial passing test method (e.g. `func testPackageBuilds() {}` or an `XCTAssertTrue(true)`). This satisfies the "empty `swift test` passes" done-condition and locks in the `import Observe` consumer entry point for later conformance tests.

### Phase 2: Contract submodule

- [x] **Task 4: Add `observe-contract` as a git submodule pinned to `v0.1.2`** (depends on Task 1)
  Files: `.gitmodules`, `contract/` (submodule)
  Add `https://github.com/mind-systems/observe-contract` as a git submodule at path `contract/`, then check the submodule out at tag **`v0.1.2`** (detached HEAD at the tag commit) so the recorded gitlink points at the `v0.1.2` commit. Commands: `git submodule add https://github.com/mind-systems/observe-contract contract`, then inside `contract/` `git fetch --tags && git checkout v0.1.2`, then stage the updated gitlink from the repo root. Verify `git submodule status` shows the `v0.1.2` commit. Do not reference `contract/` files from production code in this milestone — they are consumed by the conformance test (task 10) later.

### Phase 3: Verification

- [x] **Task 5: Verify the scaffold builds and tests clean** (depends on Task 2, Task 3, Task 4)
  Files: (no source changes)
  Run `swift build` (succeeds, no warnings about missing sources) and `swift test` (runs the empty suite green). Confirm the `Observe` module exposes only `Public/` symbols (no `public` declarations outside `Public/`) and that `git submodule status` reports `contract/` at `v0.1.2`. Fix any manifest/layout issues surfaced here. This is a check task — no new files; do not add real model/exporter/context code (out of scope, tasks 02+).

## Commit Plan
- **Commit 1** (after tasks 1-3): "Add SwiftPM package skeleton with single-module Observe layout and empty test target"
- **Commit 2** (after tasks 4-5): "Pin observe-contract submodule at v0.1.2 and verify build"
