# Project Rules

> Short, actionable rules and conventions for this project. Loaded automatically by /aif-implement.

## Module Structure

- Public API surface in a single top-level namespace (no nested public modules).
- Export actor isolated behind a protocol to allow future swapping.
- `@TaskLocal` context stored in a dedicated file, not mixed with business logic.

## Logging

- SDK emits OTLP/HTTP only — no `print` or `os_log` in production paths.
