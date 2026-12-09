import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The default OTLP/HTTP transport.
///
/// POSTs a JSON-encoded OTLP payload to `endpoint` and silently discards any
/// error (network failure, timeout, non-2xx response). Retry and queuing are
/// handled upstream by the batcher.
public struct URLSessionExporter: Exporter {
    private let endpoint: URL
    private let headers: [String: String]
    private let session: URLSession

    public init(endpoint: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        self.endpoint = endpoint
        self.headers = headers
        self.session = session
    }

    public func export(_ body: Data) async {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        // Content-Type is set last so custom headers can never override it.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        // Short timeout so an unreachable endpoint degrades promptly rather than
        // blocking on URLSession.shared's 60 s default.
        request.timeoutInterval = 5

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                // 200 OK (OTLP/HTTP generic) and 204 No Content (Loki OTLP endpoint)
                // are both success. Anything else is silently dropped.
                guard http.statusCode == 200 || http.statusCode == 204 else { return }
            }
        } catch {
            // Network error, timeout, DNS failure — swallowed silently.
        }
    }
}

// URLSession is documented as thread-safe, but it does not carry a formal
// `Sendable` conformance in the macOS 13 / iOS 16 SDK (nor in older
// swift-corelibs-foundation). `endpoint: URL` is `Sendable`. Marking the
// struct `@unchecked Sendable` keeps the `Exporter` conformance sound across
// all supported SDKs without relying on platform-specific annotation variance.
extension URLSessionExporter: @unchecked Sendable {}
