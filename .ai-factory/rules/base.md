# Base Rules

> Auto-detected conventions. Edit as needed.

## Naming Conventions

- Files: `PascalCase.swift` for types, `camelCase.swift` for modules
- Types/structs/classes/actors: `PascalCase`
- Functions/variables: `camelCase`
- Constants: `camelCase` (`static let`)

## Module Structure

- Public API surface in a single top-level namespace (no nested public modules)
- Export actor isolated behind a protocol to allow future swapping
- `@TaskLocal` context stored in a dedicated file, not mixed with business logic

## Error Handling

- Export failures are silent — `log(level:_:attrs:)` never throws or propagates errors to callers
- Background `Task` or dedicated actor handles export; caller path stays synchronous

## Logging

- SDK emits OTLP/HTTP only — no `print` or `os_log` in production paths
- Honor actor isolation; flush buffered records on shutdown
