import XCTest
import Observe

// MARK: - LiveSmokeTests

/// End-to-end smoke test: emits a record via the default `URLSessionExporter` and
/// queries it back from a running local Loki instance.
///
/// When Loki is unreachable the test skips — CI without a backend stays green.
/// Run `make backend-up` from the observability root before running this test manually.
///
/// Linux/Vapor watch-point: async `URLSession` may be unreliable on Linux CI runners.
/// The skip-when-unreachable guard keeps such CI green regardless; the broker uses an
/// `AsyncHTTPClient`-backed exporter in production where `URLSession` is unavailable.
final class LiveSmokeTests: XCTestCase {

    // MARK: - Constants

    private let lokiBase    = URL(string: "http://localhost:3100")!
    private let otlpEndpoint = URL(string: "http://localhost:3100/otlp/v1/logs")!

    // MARK: - Lifecycle

    override func tearDown() async throws {
        await Observe.shutdown()
    }

    // MARK: - Loki HTTP helpers

    /// Probes `GET /ready`; throws `XCTSkip` when Loki is unreachable.
    ///
    /// Up to three attempts with a short pause to tolerate a just-starting backend.
    private func probeLokiOrSkip() async throws {
        let url = lokiBase.appendingPathComponent("ready")
        var request = URLRequest(url: url)
        request.timeoutInterval = 2

        let maxAttempts = 3
        for attempt in 0..<maxAttempts {
            do {
                let (_, response) = try await URLSession.shared.data(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                    return
                }
            } catch {
                // Network error — retry or skip below.
            }
            if attempt < maxAttempts - 1 {
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        throw XCTSkip(
            "Loki not reachable at \(lokiBase) — start it with 'make backend-up'; skipping live smoke"
        )
    }

    /// `GET /loki/api/v1/labels` — returns the list of currently indexed label names.
    ///
    /// Used to verify the label policy: only `project`, `service_name`, `level` should
    /// appear here. High-cardinality fields like `trace_id` must be absent (they are
    /// stored as structured metadata, not indexed labels).
    ///
    /// Note: in Loki 3.x the `stream` dict in `query_range` responses can include
    /// per-entry structured metadata alongside the indexed labels. The labels API is the
    /// authoritative source for what is actually indexed.
    private func lokiLabels() async throws -> [String] {
        let url = lokiBase.appendingPathComponent("loki/api/v1/labels")
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let labels = json["data"] as? [String] else {
            return []
        }
        return labels
    }

    /// `POST /flush` — pushes Loki head chunks to the store (best-effort; errors ignored).
    private func forceFlush() async {
        let url = lokiBase.appendingPathComponent("flush")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Queries `GET /loki/api/v1/query_range` and returns the `data.result` array.
    ///
    /// - Parameters:
    ///   - logql: A LogQL query string.
    ///   - sinceSeconds: How far back to start the query window (default 1 h).
    ///   - untilSeconds: How far ahead to end the query window (default 5 min).
    private func queryRange(
        _ logql: String,
        sinceSeconds: Double = 3600,
        untilSeconds: Double = 300
    ) async throws -> [[String: Any]] {
        let nowNs   = Date().timeIntervalSince1970 * 1_000_000_000
        let startNs = UInt64(max(0, nowNs - sinceSeconds * 1_000_000_000))
        let endNs   = UInt64(nowNs + untilSeconds * 1_000_000_000)

        var components = URLComponents(
            url: lokiBase.appendingPathComponent("loki/api/v1/query_range"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "query", value: logql),
            URLQueryItem(name: "start", value: "\(startNs)"),
            URLQueryItem(name: "end",   value: "\(endNs)"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 10

        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json    = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataObj = json["data"] as? [String: Any],
              let result  = dataObj["result"] as? [[String: Any]] else {
            return []
        }
        return result
    }

    // MARK: - Poll helper

    /// Polls `condition` every `interval` seconds until it returns `true` or `deadline` elapses.
    private func waitUntil(
        deadline: TimeInterval = 2.0,
        interval: TimeInterval = 0.5,
        condition: @escaping () async -> Bool
    ) async {
        let end = Date().addingTimeInterval(deadline)
        while Date() < end {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
        }
    }

    // MARK: - ID helpers

    /// 32-character lowercase hex string — no external crypto dependency.
    private func randomTraceId() -> String {
        let a = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let b = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return String((a + b).prefix(32))
    }

    /// 16-character lowercase hex string — no external crypto dependency.
    private func randomSpanId() -> String {
        String(
            UUID().uuidString
                .replacingOccurrences(of: "-", with: "")
                .lowercased()
                .prefix(16)
        )
    }

    // MARK: - Smoke test

    func testLiveSmokeToLoki() async throws {
        // 1. Skip when Loki is unreachable — must happen before any SDK state is created.
        try await probeLokiOrSkip()

        // 2. Start SDK with the default URLSessionExporter (no injected exporter).
        //    Small batch interval so the flush is prompt.
        Observe.start(InitOptions(
            project: "observe-swift-smoke",
            service: "live-smoke",
            endpoint: otlpEndpoint,
            batch: BatcherConfig(interval: .milliseconds(50))
        ))

        // 3. Build a per-run trace context and emit one log record inside it.
        let traceId = randomTraceId()
        let spanId  = randomSpanId()
        var carrier = DictionaryCarrier()
        carrier.set("traceparent", "00-\(traceId)-\(spanId)-01")
        guard let ctx = Observe.extract(from: carrier) else {
            XCTFail("Failed to parse traceparent — check that extract() is wired correctly")
            return
        }

        Observe.withContext(ctx) {
            Observe.log(.info, "live-smoke", attrs: ["run.id": traceId])
        }

        // 4. Flush the SDK buffer, then force Loki to flush its head chunks to the store.
        await Observe.flush()
        await forceFlush()

        // 5. Bounded-poll until the record appears in Loki (up to 15 s, 0.5 s interval).
        let logql =
            "{project=\"observe-swift-smoke\", service_name=\"live-smoke\", level=\"info\"}" +
            " | trace_id=\"\(traceId)\""
        var results: [[String: Any]] = []
        await waitUntil(deadline: 15.0, interval: 0.5) {
            guard let r = try? await self.queryRange(logql) else { return false }
            results = r
            return !r.isEmpty
        }

        // 6. Assert the record was retrieved with the correct labels.
        guard !results.isEmpty else {
            XCTFail("""
                Live smoke record not found in Loki after 15 s.
                LogQL: \(logql)
                trace_id: \(traceId)
                The record was POSTed to '\(otlpEndpoint)' but was not retrieved from Loki.
                """)
            return
        }

        guard let stream = results.first?["stream"] as? [String: Any] else {
            XCTFail("First Loki result has no 'stream' dict")
            return
        }

        XCTAssertEqual(stream["project"] as? String, "observe-swift-smoke",
                       "Loki label 'project' must match the SDK project name")
        XCTAssertEqual(stream["service_name"] as? String, "live-smoke",
                       "Loki label 'service_name' must be 'live-smoke' (service.name → service_name mapping)")
        XCTAssertEqual(stream["level"] as? String, "info",
                       "Loki label 'level' must be 'info'")

        // Verify the label policy: only the three low-cardinality labels are indexed.
        // In Loki 3.x the `stream` dict in query_range responses may include per-entry
        // structured metadata alongside the indexed labels, so the authoritative check is
        // the /loki/api/v1/labels endpoint — it lists only the TSDB-indexed label names.
        let indexedLabels = (try? await lokiLabels()) ?? []
        XCTAssertTrue(indexedLabels.contains("project"),
                      "Loki index label 'project' must be present")
        XCTAssertTrue(indexedLabels.contains("service_name"),
                      "Loki index label 'service_name' must be present")
        XCTAssertTrue(indexedLabels.contains("level"),
                      "Loki index label 'level' must be present")
        // trace_id must NOT be indexed — it stays in structured metadata and is queryable
        // only via a pipeline filter (`| trace_id="..."`). The successful query above proves
        // it is already findable that way.
        XCTAssertFalse(indexedLabels.contains("trace_id"),
                       "trace_id must NOT be a Loki index label — it must stay as structured metadata")
    }
}
