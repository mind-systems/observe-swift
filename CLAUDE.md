# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A thin, generic **Swift logging SDK that speaks OpenTelemetry OTLP/HTTP**. It is one target in a multi-platform SDK family; every target exposes the same minimal API and emits the same OTLP shape, so a backend sees a uniform stream regardless of which platform produced it.

The SDK is an integration surface, not an application. A host wires it in at a single point — the place its existing logger flushes output — and nothing else in the host changes. The SDK owns transport (OTLP/HTTP), the record shape, ambient trace correlation, and graceful degradation; it owns no business logic and no backend knowledge.

## The contract (OTLP boundary)

The SDK's only knowledge of the outside world is **one OTLP endpoint URL**, supplied by configuration. It posts OTLP log records over HTTP to that URL. It never encodes anything backend-specific — no storage engine, no query language, no vendor API. The backend behind the endpoint is swappable without touching this SDK.

This contract is shared verbatim across all platform targets in the family. Changing the public API, the resource attributes, or the wire format here means changing it everywhere — treat those three as frozen and cross-platform. The frozen contract itself lives in the **`observe-contract`** repo (spec text + golden fixtures), pinned as a dev-time dependency by git tag; the serializer is verified field-for-field against its `golden-record.json`.

## Public API

A uniform, minimal surface (same vocabulary on every platform; Swift idioms apply):

- `init(project:service:)` — sets the resource attributes (`project`, `service.name`, a fresh `service.instance.id`) and emits the `service.start` restart marker.
- `log(level:_:attrs:)` — the one call the host's logging sink makes. Accepts a level, a message, and optional structured attributes.
- `startSpan` / `withSpan` — open trace spans. Logs carry `trace_id` from the active span today; span export over the same OTLP endpoint is additive later.
- context `inject` / `extract` — write/read trace context for outbound and inbound calls: HTTP `traceparent` header and gRPC metadata.

## Resource attributes & restart marker

Every record carries `project`, `service.name`, and `service.instance.id`. The instance id is generated fresh on each `init` (each process start), and `init` emits a `service.start` event. "Everything since the last restart" is then a query for records after the latest `service.start` for that service — so make the marker reliable and the instance id genuinely per-process.

## Ambient trace context

`trace_id` is never threaded through call-site arguments. It flows through **`@TaskLocal`** ambient storage: the SDK reads the active trace context from the task-local when building a record, so call sites stay untouched. `withSpan` binds the task-local for the duration of the enclosed work.

## Trace propagation

Outbound: `inject` writes `traceparent` into HTTP headers and trace context into gRPC metadata. Inbound: `extract` reconstructs the context from the same carriers and binds it ambiently so downstream logs share the `trace_id`. Propagation is the SDK's job; the host's request/response code does not handle correlation ids.

## Never break the host

A failed, slow, or unreachable export must **degrade silently** — drop or buffer — and never throw back into the caller's `log` path. Export work runs off the caller's path (background task / dedicated actor); `log` returns promptly. Honor actor isolation and flush any buffered records on shutdown.

## Attribute discipline

The SDK always sets exactly the small fixed set of primary identifying attributes (`project`, `service`, `level`). Everything else — `trace_id`, entity ids, free text — goes into the record body / attributes, never added as further top-level identifying dimensions. This keeps the identifying set low-cardinality for any backend that indexes it.

## Distribution

Consumers add the SDK as a **Swift Package Manager dependency by git URL, pinned to a tag** (e.g. `.exact("0.1.0")`). There is no registry release. Tag releases deliberately; pinned consumers upgrade by bumping the tag.

## Documentation

| Guide | Path | Description |
|-------|------|-------------|
| Broker integration | `docs/broker-integration.md` | Wiring the tradeoxy broker's `actor Logger` to OTLP via the SDK's single-line sink adapter |

## Language

All files — code, docs, config — are written in **English**, regardless of the conversation language.
