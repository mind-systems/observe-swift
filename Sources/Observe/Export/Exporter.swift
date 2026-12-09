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
/// `URLSessionExporter` works on every platform, Linux included from Swift 6.0
/// (via FoundationNetworking). A host on an older Linux toolchain, or one that wants
/// a NIO-native transport, injects its own exporter through this protocol — no change
/// to core is required, and `AsyncHTTPClient` is **never** a core dependency.
public protocol Exporter: Sendable {
    /// Deliver `body` (a JSON-encoded OTLP `ExportLogsServiceRequest`) to the backend.
    ///
    /// Implementations must not throw. Any error must be absorbed silently.
    func export(_ body: Data) async
}
