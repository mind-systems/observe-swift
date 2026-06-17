# 11 — Live smoke vs local Loki

**Task:** ROADMAP → Verification → "Live smoke vs local Loki"
**Contract:** `observe-contract@v0.1.2` + root `docs/backend.md` (running local Loki via `make backend-up`; label policy `project`/`service_name`/`level`)
**Depth:** full for the guarded-skip decision (Q5).

## Goal

Prove that a record emitted by observe-swift actually lands in running Loki with the correct label set and is queryable by `trace_id` — the end-to-end path, mirroring `backend-verify`.

## Design

- An **`XCTest`** that imports the SDK via **`import Observe`** (consumer path; same note-13 guard as task 10) and: init + `log` → POST through the default `URLSessionExporter` to `http://localhost:3100/otlp/v1/logs` → query back via LogQL (`/loki/api/v1/query_range`).
- Assert labels `project` / `service_name` / `level` are present and correct (note `service.name` materializes as the Loki label `service_name`), and that `trace_id` is queryable as **structured metadata** (not a label).
- **Guarded / skippable when Loki is unreachable** (Q5, mirrors observe-dart / observe-js): probe the endpoint first; if down, `XCTSkip` so CI without a backend stays green. "Required for passing when the backend is up; clean skip when not."

## Edge cases / watch

- Allow for Loki ingestion lag — poll/retry the query for a short bounded window before asserting.
- Use a unique marker (fresh `service.instance.id` / a random attribute value) per run so the query matches only this run's record.
- This exercises the default `URLSessionExporter`; on a Linux CI runner mind the task-03 watch-point (the async `URLSession` may need the `AsyncHTTPClient`-backed exporter instead).

## Out of scope

Field-for-field serialization correctness (task 10, offline). Any host-side gRPC/Vapor integration test.

## Done when

With the backend up, a record emitted by observe-swift is retrievable from running Loki with the correct `project`/`service_name`/`level` labels and `trace_id` in structured metadata; with the backend down, the test `XCTSkip`s cleanly.
