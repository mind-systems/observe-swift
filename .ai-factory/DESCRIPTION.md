# observe-swift

## Overview

A thin Swift logging SDK that emits OpenTelemetry OTLP/HTTP. Part of a multi-platform SDK family — every target in the family exposes the same minimal API and emits the same OTLP wire format, so the backend sees a uniform stream regardless of platform.

## Core Features

- Ambient trace context via `@TaskLocal` — `trace_id` flows without threading through call-site arguments
- Background actor for export; `log` returns promptly and never throws into the host
- Graceful degradation — a failed or unreachable endpoint drops or buffers silently
- Actor-isolated buffer with flush-on-shutdown
- Trace propagation: `inject` / `extract` for HTTP `traceparent` and gRPC metadata

## Tech Stack

- **Language:** Swift
- **Platform:** macOS / iOS (Swift concurrency — `async`/`await`, actors, `@TaskLocal`)
- **Wire protocol:** OTLP/HTTP (JSON)
- **Distribution:** Swift Package Manager git dependency pinned to a tag (no registry)

## Public API

- `init(project:service:)` — resource attributes + `service.start` marker
- `log(level:_:attrs:)` — the one call the host sink makes
- `startSpan` / `withSpan` — span lifecycle; logs carry `trace_id` from the active task-local
- `inject` / `extract` — trace context propagation for HTTP headers and gRPC metadata

## Architecture

See `.ai-factory/ARCHITECTURE.md` for module boundaries and dependency rules.
Pattern: Structured Modules (Technical Layers)
