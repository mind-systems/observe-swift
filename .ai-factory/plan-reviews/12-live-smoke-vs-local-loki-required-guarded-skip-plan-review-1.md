# Plan Review: Live smoke vs local Loki (required, guarded-skip)

**Plan:** `12-live-smoke-vs-local-loki-required-guarded-skip.md`
**Files Reviewed:** plan + targeted source (`Runtime.swift`, `URLSessionExporter.swift`, `Logging.swift`, `Correlation.swift`, `Propagation.swift`, `InitOptions.swift`, `ConformanceTests.swift`), `backend/verify.sh`, `docs/backend.md`, ROADMAP, note-11.
**Risk Level:** 🟢 Low

This is a well-researched plan. The reconnaissance is accurate against the actual codebase: `Observe.start` does build the default `URLSessionExporter(endpoint:)` when no exporter is injected (`Runtime.swift:54-55`); the exporter POSTs JSON and accepts 200/204 (`URLSessionExporter.swift:29-31`); live records are now-stamped via `nowUnixNanoString()` (`Logging.swift:94-95`); the public consumer surface (`InitOptions`, `extract`, sync `withContext`, `DictionaryCarrier`, `flush`, `shutdown`) all exists and matches the patterns used in `ConformanceTests.swift`. The label policy, `/ready`, `/flush`, `query_range` (nanosecond epoch), and the `| trace_id="..."` structured-metadata filter all match `backend/verify.sh` and `docs/backend.md`. The guarded-skip-before-`start` ordering is sound, and `make backend-up` exists in the root Makefile.

### Context Gates

- **Architecture (`ARCHITECTURE.md`):** PASS. The dependency rule "SDK → Loki/Grafana specifics ❌" applies to the SDK core, not to tests. This is a test that legitimately mirrors the Loki HTTP API (same as `verify.sh`), driven through `import Observe` (consumer path) — no backend knowledge leaks into `Sources/`. The low-cardinality label assertions (`project`/`service_name`/`level` only, `trace_id` as structured metadata) actively enforce principle #6. No violation.
- **Rules (`RULES.md`):** WARN — file not present; no explicit convention rules to check.
- **Roadmap (`observe-swift/.ai-factory/ROADMAP.md`):** PASS. This is the sole remaining unchecked task ("Live smoke vs local Loki") and the milestone DoD's "live smoke against local Loki green when up, clean-skip when down." Linkage is explicit. Scope (no source changes, test-only) matches the task.
- **skill-context (`aif-review/SKILL.md`):** not present — no project-specific review overrides.

### Critical Issues

None blocking. One correctness trap must be honored during implementation (see watch-point 1).

### Watch-points (address during implementation)

1. **`randomTraceId()`/`randomSpanId()` MUST lowercase the UUID hex — this is a correctness requirement, not a style choice.** `Propagation.swift:63` validates the traceparent with `isHex` = `s.allSatisfy { "0123456789abcdef".contains($0) }` — **lowercase only**. `UUID().uuidString` in Swift returns **uppercase** hex (e.g. `E621E1F8-...`). If the derivation strips dashes but forgets `.lowercased()`, `Observe.extract(from:)` returns `nil`, the `guard let ctx` fails, and the test breaks (or silently logs without a trace id, then the query never matches). The plan's Task-1 signature does say "32 lowercase hex / 16 lowercase hex", so the intent is captured — but the derivation hint ("derive from `UUID().uuidString` hex") is exactly where this bug is introduced. Make `.lowercased()` explicit.

2. **"Concat two UUIDs for 32 / truncate for 16" is inaccurate.** A single `UUID().uuidString` with dashes removed is *already* exactly 32 hex characters → that is the full `traceId`. The `spanId` (16 hex) is half of one UUID. No second UUID is needed; concatenating two would produce 64 chars requiring truncation anyway. Minor, but the implementer should not over-build this.

3. **`otlpEndpoint` must be a `URL`, not a `String`.** `InitOptions.endpoint` is typed `URL` (`InitOptions.swift:13`). Task-1 writes the constant loosely; ensure it is `URL(string: "http://localhost:3100/otlp/v1/logs")!`.

4. **Enqueue/flush race is covered, but rely on the bounded poll, not on `flush()` alone.** `Observe.log` → `batcher.enqueue` is a non-blocking hand-off; `flush()`'s own doc-comment warns it "is not a barrier against `log` calls whose internal hand-off has not yet executed." The plan's 15s bounded Loki poll (plus the 50ms batcher interval, which keeps flushing) absorbs this correctly — just make sure the assertion path is the poll timing out, never a single post-`flush` query. The plan already specifies this; keep it.

### Minor Notes

- `forceFlush()` (`POST /flush`) on a *live*-timestamped record is harmless but not strictly necessary — current-time records are visible via the querier's ingester path almost immediately, unlike the 2024 fixtures in `verify.sh` that require the flush to reach the store. Keeping it mirrors `verify.sh` and does no harm; the bounded poll is what guarantees correctness either way.
- Returning `[[String: Any]]` from an `async` helper is fine for the test target, but `[String: Any]` is non-`Sendable`; if strict-concurrency checking is ever enabled on `ObserveTests` this will warn. Not a concern today.
- The skip message points to `make backend-up`, which lives in the root repo (not `observe-swift/`). That's fine as informational text, but consider noting "from the root `observability/` repo" in the message for clarity, matching Task-3's own wording.

### Positive Notes

- Correctly identifies that the test must inject **no** exporter to exercise the real `URLSessionExporter` live path — the whole point of the task.
- Probe `/ready` **before** `Observe.start` is the right ordering for a clean `XCTSkip` with no SDK state created.
- The `stream["trace_id"] == nil` assertion is a sharp way to prove `trace_id` is structured metadata, not an index label — and it composes correctly with the satisfied `| trace_id=` filter proving queryability. Directly enforces the architecture's low-cardinality principle.
- Zero new dependencies (UUID-derived ids instead of crypto) respects the pure-Swift/zero-dep baseline.
- Per-run unique `trace_id` for run isolation against a shared Loki is the correct approach and avoids cross-run flakiness.
- Reuses established patterns from `ConformanceTests.swift`/`PublicAPITests.swift` (consumer-path import, `extract`+sync `withContext`, `waitUntil`, `tearDown` shutdown) rather than inventing new ones.

The plan is solid; the watch-points above are implementation guidance, not structural defects.

PLAN_REVIEW_PASS
