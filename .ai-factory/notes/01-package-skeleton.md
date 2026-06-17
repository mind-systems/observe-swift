# 01 — Package skeleton

**Task:** ROADMAP → Foundation → "Package skeleton"
**Contract:** `observe-contract@v0.1.2` (consumed as a git submodule pinned to the tag)
**Depth:** full for the module/dependency decisions; the scaffold itself is mechanical.

## Goal

A pure-Swift SwiftPM package scaffold with the single-module layout, the contract submodule, and the test target in place — so every later task drops into an established structure.

## Design

- **`Package.swift`:** one library product/target **`Observe`**; platforms macOS/iOS (and Linux for the Vapor broker host — see task 03); Swift tools version pinned (e.g. `swift-tools-version:5.9`). **Zero product dependencies** in the `Observe` target (Foundation + Swift concurrency only). A separate **`ObserveTests`** XCTest target.
- **Layout** (per `.ai-factory/ARCHITECTURE.md` — single module, internal folders):
  - `Sources/Observe/Public/` — the **entire public surface** (`init`, `log`, `startSpan`/`withSpan`, `inject`/`extract`, public types). Everything here is `public`; everything elsewhere is `internal`.
  - `Sources/Observe/Model/` — `LogRecord`, `Level`, level table, resource builder, OTLP/JSON encoding (task 02).
  - `Sources/Observe/Export/` — the `Exporter` protocol, URLSession default exporter, background-actor batcher (tasks 03–04).
  - `Sources/Observe/Context/` — `@TaskLocal` span context, `withSpan`, propagation (tasks 05–07).
- **Contract submodule:** add `observe-contract` as a git submodule at `contract/`, pinned to tag **`v0.1.2`**. Conformance + live-smoke tests read fixtures from `contract/`.
- **Single module = the note-13 guard, structurally:** there is no inter-module boundary, so there is nothing for the public surface to fail to re-export. The dependency rules (`Public/`→all, `Export/`/`Context/`→`Model/` only, `Model/`→nothing) are review-enforced module hygiene, not separate targets. **If the package is ever split into core + public targets, an `@_exported import` of the core from the public target becomes mandatory** (see task 08).
- **Pipeline:** `swift build` + `swift test`. No codegen step.

## Edge cases / watch

- Keep the `Observe` target free of any third-party dependency — the `Exporter` protocol (task 03) is the seam for host-injected transports, not a core dependency.
- Do not pre-split into multiple modules without need; the single module is what makes note-13 structurally impossible here.

## Out of scope

Any model/exporter/context code (tasks 02+). Registry publishing (distribution is SwiftPM git-tag only).

## Done when

`swift build` succeeds; `swift test` runs an empty suite; the `Observe` module exposes only `Public/` symbols; the `contract/` submodule is present at `v0.1.2`.
