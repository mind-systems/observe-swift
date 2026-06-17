# Plan: OTLP/HTTP JSON exporter

## Context
Add the transport seam: an `Exporter` protocol plus a zero-dependency default `URLSessionExporter` that POSTs an already-assembled OTLP/JSON payload to the configured endpoint and degrades silently — never throwing into the host. The protocol is the swap point for host-injected transports (e.g. an `AsyncHTTPClient`-backed exporter on Linux/Vapor).

## Settings
- Testing: no
- Logging: minimal
- Docs: no

## Tasks

### Phase 1: Transport seam

- [x] **Task 1: Define the `Exporter` protocol**
  Files: `Sources/Observe/Export/Exporter.swift`
  Declare `public protocol Exporter: Sendable { func export(_ body: Data) async }`. The single async method takes a ready-to-send `Data` payload (the JSON-encoded `ExportLogsServiceRequest`, encoded upstream by the batcher in task 04) and returns nothing — it must never `throw`, so the signature has no `throws`. `Sendable` is mandatory: the exporter is held by the background-actor batcher (task 04) and must cross actor boundaries safely. Add a short doc comment stating the never-throws / silent-degradation contract and that this is the host-injection seam. Lives in `Export/` and imports only Foundation (for `Data`) — in this slice `Export/` depends on nothing beyond Foundation; `Model/` ownership of OTLP encoding stays upstream. The opaque `Data` seam also avoids touching the `Model` envelope types' access levels (they are currently `internal`).

- [x] **Task 2: Implement the default `URLSessionExporter`** (depends on Task 1)
  Files: `Sources/Observe/Export/URLSessionExporter.swift`
  `public struct URLSessionExporter: Exporter` with `public init(endpoint: URL, session: URLSession = .shared)`. In `export(_:)`:
  - Build a `URLRequest(url: endpoint)`, set `httpMethod = "POST"`, set header `Content-Type: application/json`, assign `httpBody = body`.
  - Set a short `request.timeoutInterval` (e.g. **5s**) so an unreachable endpoint degrades *promptly* rather than hanging on `URLSession.shared`'s 60s default — consistent with the "export off the caller path, return promptly" contract. (The batcher in task 04 also bounds concurrency, but a small per-request timeout is cheap to specify here.)
  - `await` the send via `try? await session.data(for: request)` (or wrap in `do/catch`) so any thrown error (offline, DNS, timeout) is swallowed.
  - On a returned response, accept only HTTP status **200** or **204** as success (generic OTLP/HTTP returns 200 with a body; Loki's native OTLP endpoint returns 204 No Content); treat any other status (non-2xx) and any thrown error as a silent failure — return normally either way. **Never rethrow.**
  - Optional lightweight diagnostic only (e.g. an internal no-op `onError` closure or nothing) — do not surface failures to the caller and do not retry or buffer (retry/queue is the batcher's job, task 04).
  - **Sendability:** `URLSessionExporter` conforms to `Exporter: Sendable`, but `URLSession` is an `NSObject` subclass that is **not** formally `Sendable` on the macOS 13 / iOS 16 SDK (thread-safe by documentation, but no `Sendable` conformance), so the compiler will flag the stored `session` property. Mark the struct `@unchecked Sendable` with a one-line justification comment (`URLSession` is thread-safe; the only other stored field, `endpoint: URL`, is `Sendable`). This keeps the conformance honest across Apple SDKs and swift-corelibs-foundation, whose `Sendable` annotations diverge — do not rely on an implicit `URLSession: Sendable`.

### Phase 2: Linux/Vapor seam documentation

- [x] **Task 3: Document the Linux watch-point and injection path** (depends on Task 1, Task 2)
  Files: `Sources/Observe/Export/Exporter.swift`
  Add a doc comment on the protocol (or a brief adjacent note) recording the Linux/Vapor watch-point: swift-corelibs-foundation's async `URLSession.data(for:)` landed late and was historically unreliable on older toolchains, so the default `URLSessionExporter` must be verified on the broker's pinned Swift version before being relied on there. State that the mitigation is exactly this protocol — on Linux the host injects an `AsyncHTTPClient`-backed exporter through `Exporter` with no change to core, and `AsyncHTTPClient` is never a core dependency (it lives in the host-supplied exporter). No code dependency is added here; this is documentation of the seam only.
