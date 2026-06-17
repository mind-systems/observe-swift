import Foundation

/// The transport seam for OTLP log payloads.
///
/// `export(_:)` receives a fully assembled, JSON-encoded `ExportLogsServiceRequest`
/// as raw `Data` and delivers it to the configured backend. The method **must never
/// throw** — any delivery failure (network error, non-2xx response, timeout) must
/// be handled silently (drop or buffer) so the caller's log path is never disrupted.
///
/// Conforming types are held by the background-actor batcher and must therefore be
/// `Sendable`.
///
/// ## Host injection
///
/// This protocol is the swap point for host-supplied transports. The default
/// `URLSessionExporter` is suitable for Apple platforms; on Linux/Vapor the host
/// injects an `AsyncHTTPClient`-backed exporter through this protocol — no change
/// to core is required.
///
/// ### Linux / Vapor watch-point
///
/// swift-corelibs-foundation's async `URLSession.data(for:)` API landed late and
/// was historically unreliable on older Linux toolchains. Verify `URLSessionExporter`
/// on the broker's pinned Swift version before relying on it there.  The mitigation
/// is exactly this protocol: on Linux the host injects an `AsyncHTTPClient`-backed
/// exporter — `AsyncHTTPClient` is **never** a core dependency (it lives entirely in
/// the host-supplied exporter, not here).
public protocol Exporter: Sendable {
    /// Deliver `body` (a JSON-encoded OTLP `ExportLogsServiceRequest`) to the backend.
    ///
    /// Implementations must not throw. Any error must be absorbed silently.
    func export(_ body: Data) async
}
