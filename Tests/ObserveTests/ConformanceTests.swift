import XCTest
import Observe

// MARK: - CapturingExporter

/// Consumer-path capturing transport: conforms to the public `Exporter` protocol only,
/// no `@testable import` required. Records every payload for later inspection.
private actor CapturingExporter: Exporter {
    private(set) var payloads: [Data] = []

    func export(_ body: Data) async {
        payloads.append(body)
    }
}

// MARK: - Poll helper

private func waitUntil(
    deadline: TimeInterval = 2.0,
    interval: TimeInterval = 0.02,
    condition: @escaping () async -> Bool
) async {
    let end = Date().addingTimeInterval(deadline)
    while Date() < end {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
    }
}

// MARK: - ConformanceTests

/// Offline contract-conformance suite.
///
/// Proves that `observe-swift` serializes exactly what `observe-contract@v0.1.2` pins —
/// golden log record, `service.start` marker, level table, and WATCH-POINT #1 JSON field
/// shapes — with no live backend, driven entirely through `import Observe` (consumer path).
final class ConformanceTests: XCTestCase {

    override func tearDown() async throws {
        await Observe.shutdown()
    }

    // MARK: - Scaffolding helpers

    private func defaultOptions(exporter: any Exporter) -> InitOptions {
        InitOptions(
            project: "example-project",
            service: "example-service",
            endpoint: URL(string: "http://localhost:3100")!,
            exporter: exporter,
            batch: BatcherConfig(maxBatch: 100, maxQueue: 2048, interval: .milliseconds(50))
        )
    }

    /// Resolves the `contract/` directory by walking up from this source file.
    /// Path: ConformanceTests.swift → ObserveTests/ → Tests/ → package root → contract/
    private func contractDir() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // drop filename
            .deletingLastPathComponent()   // drop ObserveTests/
            .deletingLastPathComponent()   // drop Tests/
            .appendingPathComponent("contract")
    }

    /// Loads a contract fixture file and decodes it as a JSON object.
    private func loadFixtureObject(_ relativePath: String) throws -> [String: Any] {
        let url = contractDir().appendingPathComponent(relativePath)
        let data = try Data(contentsOf: url)
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "ConformanceTests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Expected JSON object at \(relativePath)"]
            )
        }
        return dict
    }

    /// Decodes a captured exporter payload as a JSON object.
    private func decodeObject(_ data: Data) throws -> [String: Any] {
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "ConformanceTests", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Expected JSON object in captured payload"]
            )
        }
        return dict
    }

    private static let volatilePlaceholder = "VOLATILE"

    /// Returns a copy of an OTLP request dict with volatile fields replaced by a fixed
    /// placeholder so two requests can be compared structurally without timestamp noise.
    ///
    /// Volatile fields: `timeUnixNano`, `observedTimeUnixNano` (per log record) and
    /// the `service.instance.id` resource-attribute value.
    private func normalizeVolatile(_ obj: [String: Any]) -> [String: Any] {
        var result = obj
        guard var resourceLogs = result["resourceLogs"] as? [[String: Any]] else {
            return result
        }
        for (rlIdx, var rl) in resourceLogs.enumerated() {
            // Normalize service.instance.id in resource attributes
            if var resource = rl["resource"] as? [String: Any],
               var attrs = resource["attributes"] as? [[String: Any]] {
                for (attrIdx, var attr) in attrs.enumerated() {
                    if attr["key"] as? String == "service.instance.id",
                       var value = attr["value"] as? [String: Any] {
                        value["stringValue"] = Self.volatilePlaceholder
                        attr["value"] = value
                        attrs[attrIdx] = attr
                    }
                }
                resource["attributes"] = attrs
                rl["resource"] = resource
            }
            // Normalize time fields across all log records
            if var scopeLogs = rl["scopeLogs"] as? [[String: Any]] {
                for (slIdx, var sl) in scopeLogs.enumerated() {
                    if var logRecords = sl["logRecords"] as? [[String: Any]] {
                        for (lrIdx, var lr) in logRecords.enumerated() {
                            lr["timeUnixNano"] = Self.volatilePlaceholder
                            lr["observedTimeUnixNano"] = Self.volatilePlaceholder
                            logRecords[lrIdx] = lr
                        }
                        sl["logRecords"] = logRecords
                    }
                    scopeLogs[slIdx] = sl
                }
                rl["scopeLogs"] = scopeLogs
            }
            resourceLogs[rlIdx] = rl
        }
        result["resourceLogs"] = resourceLogs
        return result
    }

    /// Deep-compares two OTLP request dicts via a JSON round-trip so nested containers
    /// are all Objective-C types and `NSDictionary.isEqual` works correctly.
    private func assertDeepEqual(
        _ captured: [String: Any],
        _ fixture: [String: Any],
        _ message: String = ""
    ) throws {
        let capturedData = try JSONSerialization.data(withJSONObject: captured)
        let fixtureData  = try JSONSerialization.data(withJSONObject: fixture)
        let capturedNS = try JSONSerialization.jsonObject(with: capturedData) as! NSDictionary
        let fixtureNS  = try JSONSerialization.jsonObject(with: fixtureData)  as! NSDictionary
        XCTAssertEqual(capturedNS, fixtureNS, message)
    }

    /// Searches all captured payloads for a log record whose `body.stringValue` matches
    /// `targetBody`. Returns the record plus its enclosing resource and scope when found.
    private func findRecord(
        body targetBody: String,
        in payloads: [Data]
    ) -> (record: [String: Any], resource: [String: Any], scope: [String: Any])? {
        for data in payloads {
            guard let obj = try? decodeObject(data),
                  let resourceLogs = obj["resourceLogs"] as? [[String: Any]] else { continue }
            for rl in resourceLogs {
                guard let resource = rl["resource"] as? [String: Any],
                      let scopeLogs = rl["scopeLogs"] as? [[String: Any]] else { continue }
                for sl in scopeLogs {
                    guard let scope = sl["scope"] as? [String: Any],
                          let logRecords = sl["logRecords"] as? [[String: Any]] else { continue }
                    for lr in logRecords {
                        if (lr["body"] as? [String: Any])?["stringValue"] as? String == targetBody {
                            return (lr, resource, scope)
                        }
                    }
                }
            }
        }
        return nil
    }

    /// Searches all captured payloads for a log record whose top-level `eventName` matches
    /// `name`. Returns the record plus its enclosing resource and scope when found.
    private func findRecord(
        eventName name: String,
        in payloads: [Data]
    ) -> (record: [String: Any], resource: [String: Any], scope: [String: Any])? {
        for data in payloads {
            guard let obj = try? decodeObject(data),
                  let resourceLogs = obj["resourceLogs"] as? [[String: Any]] else { continue }
            for rl in resourceLogs {
                guard let resource = rl["resource"] as? [String: Any],
                      let scopeLogs = rl["scopeLogs"] as? [[String: Any]] else { continue }
                for sl in scopeLogs {
                    guard let scope = sl["scope"] as? [String: Any],
                          let logRecords = sl["logRecords"] as? [[String: Any]] else { continue }
                    for lr in logRecords {
                        if lr["eventName"] as? String == name {
                            return (lr, resource, scope)
                        }
                    }
                }
            }
        }
        return nil
    }

    /// Wraps a single log record, its resource, and scope into a minimal OTLP request dict
    /// matching the shape of the contract fixture files.
    private func buildSingleRecordRequest(
        resource: [String: Any],
        scope: [String: Any],
        record: [String: Any]
    ) -> [String: Any] {
        [
            "resourceLogs": [
                [
                    "resource": resource,
                    "scopeLogs": [
                        [
                            "scope": scope,
                            "logRecords": [record],
                        ] as [String: Any],
                    ],
                ] as [String: Any],
            ],
        ]
    }

    // MARK: - Task 2: Submodule pin guard

    func testContractPinnedToV012() throws {
        let fixture = try loadFixtureObject("levels.json")
        let version = fixture["version"] as? String
        XCTAssertEqual(
            version, "0.1.2",
            """
            Contract submodule is at the wrong version.
            Expected: "0.1.2"  Got: \(version ?? "<missing>")
            Run inside observe-swift/:
              git submodule update --init contract
              git -C contract checkout v0.1.2
            """
        )
    }

    // MARK: - Task 3: Golden record structural conformance

    func testGoldenRecordConformance() async throws {
        let capturing = CapturingExporter()
        Observe.start(defaultOptions(exporter: capturing))

        // Wait for service.start to confirm the batcher is running.
        await waitUntil {
            let payloads = await capturing.payloads
            return self.findRecord(eventName: "service.start", in: payloads) != nil
        }

        // Bind the golden record's deterministic trace context from the contract traceparent.
        var carrier = DictionaryCarrier()
        carrier.set("traceparent", "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01")
        guard let ctx = Observe.extract(from: carrier) else {
            XCTFail("Failed to parse golden traceparent — check that extract() is wired correctly")
            return
        }

        Observe.withContext(ctx) {
            Observe.log(.info, "order placed", attrs: ["order.id": "A-1024"])
        }
        await Observe.flush()

        await waitUntil {
            let payloads = await capturing.payloads
            return self.findRecord(body: "order placed", in: payloads) != nil
        }

        let payloads = await capturing.payloads
        guard let (record, resource, scope) = findRecord(body: "order placed", in: payloads) else {
            XCTFail("'order placed' log record not found in captured payloads")
            return
        }

        let capturedRequest = buildSingleRecordRequest(resource: resource, scope: scope, record: record)
        let goldenFixture   = try loadFixtureObject("golden-record.json")

        try assertDeepEqual(
            normalizeVolatile(capturedRequest),
            normalizeVolatile(goldenFixture),
            "Captured OTLP request does not deep-equal golden-record.json after normalizing volatile fields"
        )

        // Additionally verify array order is preserved: level first, then order.id.
        guard let attrs = record["attributes"] as? [[String: Any]], attrs.count >= 2 else {
            XCTFail("logRecord 'attributes' must be an array with at least 2 elements")
            return
        }
        XCTAssertEqual(attrs[0]["key"] as? String, "level",
                       "First attribute key must be 'level'")
        XCTAssertEqual(attrs[1]["key"] as? String, "order.id",
                       "Second attribute key must be 'order.id'")
    }

    // MARK: - Task 4: service.start marker structural conformance

    func testServiceStartConformance() async throws {
        let capturing = CapturingExporter()
        Observe.start(defaultOptions(exporter: capturing))

        await waitUntil {
            let payloads = await capturing.payloads
            return self.findRecord(eventName: "service.start", in: payloads) != nil
        }
        await Observe.flush()

        let payloads = await capturing.payloads
        guard let (record, resource, scope) = findRecord(eventName: "service.start", in: payloads) else {
            XCTFail("service.start record not found in captured payloads")
            return
        }

        let capturedRequest = buildSingleRecordRequest(resource: resource, scope: scope, record: record)
        let fixtureRequest  = try loadFixtureObject("fixtures/service-start.json")

        try assertDeepEqual(
            normalizeVolatile(capturedRequest),
            normalizeVolatile(fixtureRequest),
            "Captured service.start does not deep-equal fixtures/service-start.json"
        )

        // Structural assertions in addition to the deep comparison.
        XCTAssertEqual(record["eventName"] as? String, "service.start",
                       "service.start record must carry eventName 'service.start'")

        let body = record["body"] as? [String: Any]
        XCTAssertEqual(body?["stringValue"] as? String, "service.start",
                       "service.start body must be stringValue 'service.start'")

        guard let attrs = record["attributes"] as? [[String: Any]] else {
            XCTFail("service.start record must have an 'attributes' array")
            return
        }
        XCTAssertEqual(attrs.count, 2,
                       "service.start must have exactly 2 attributes: level and event.name")
        XCTAssertEqual(attrs[0]["key"] as? String, "level",
                       "First attribute must be 'level'")
        XCTAssertEqual(
            (attrs[0]["value"] as? [String: Any])?["stringValue"] as? String, "info",
            "level attribute value must be 'info'"
        )
        XCTAssertEqual(attrs[1]["key"] as? String, "event.name",
                       "Second attribute must be 'event.name'")
        XCTAssertEqual(
            (attrs[1]["value"] as? [String: Any])?["stringValue"] as? String, "service.start",
            "event.name attribute value must be 'service.start'"
        )

        XCTAssertNil(record["traceId"], "service.start must not carry traceId")
        XCTAssertNil(record["spanId"],  "service.start must not carry spanId")
        XCTAssertNil(record["flags"],   "service.start must not carry flags")
    }

    // MARK: - Task 5: WATCH-POINT #1 — JSON field-shape assertions

    func testJsonFieldShapes() async throws {
        let capturing = CapturingExporter()
        Observe.start(defaultOptions(exporter: capturing))

        await waitUntil {
            let payloads = await capturing.payloads
            return self.findRecord(eventName: "service.start", in: payloads) != nil
        }

        // Bind a trace context so flags is present in the emitted record.
        var carrier = DictionaryCarrier()
        carrier.set("traceparent", "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01")
        guard let ctx = Observe.extract(from: carrier) else {
            XCTFail("Failed to parse traceparent")
            return
        }

        Observe.withContext(ctx) {
            // attrs: ["count": 7] exercises AnyValue.intValue encoding.
            Observe.log(.info, "shape", attrs: ["count": 7])
        }
        await Observe.flush()

        await waitUntil {
            let payloads = await capturing.payloads
            return self.findRecord(body: "shape", in: payloads) != nil
        }

        let payloads = await capturing.payloads
        guard let (record, _, _) = findRecord(body: "shape", in: payloads) else {
            XCTFail("'shape' log record not found in captured payloads")
            return
        }

        // OTLP spec: 64-bit nanosecond timestamps are decimal strings, never JSON numbers.
        XCTAssertTrue(record["timeUnixNano"] is String,
                      "timeUnixNano must be a JSON string, not a number")
        XCTAssertTrue(record["observedTimeUnixNano"] is String,
                      "observedTimeUnixNano must be a JSON string, not a number")

        // OTLP spec: 64-bit integer attribute values are decimal strings, never JSON numbers.
        let attrs = record["attributes"] as? [[String: Any]]
        let countAttr  = attrs?.first { $0["key"] as? String == "count" }
        let countValue = countAttr?["value"] as? [String: Any]
        XCTAssertTrue(countValue?["intValue"] is String,
                      "intValue for an Int attribute must be a JSON string, not a number")

        // OTLP spec: severityNumber is a small integer — must be a JSON number.
        XCTAssertTrue(record["severityNumber"] is NSNumber,
                      "severityNumber must be a JSON number")
        XCTAssertFalse(record["severityNumber"] is String,
                       "severityNumber must not be a JSON string")

        // OTLP spec: flags is a uint32 — must be a JSON number.
        XCTAssertTrue(record["flags"] is NSNumber,
                      "flags must be a JSON number when trace context is active")
        XCTAssertFalse(record["flags"] is String,
                       "flags must not be a JSON string")
    }

    // MARK: - Task 6: WATCH-POINT #3 — level table conformance

    func testLevelTableMatchesContract() async throws {
        let capturing = CapturingExporter()
        Observe.start(defaultOptions(exporter: capturing))

        let fixture = try loadFixtureObject("levels.json")
        guard let levelsDict = fixture["levels"] as? [String: Any] else {
            XCTFail("levels.json must contain a top-level 'levels' object")
            return
        }

        let levelMapping: [(token: String, level: Level)] = [
            ("trace", .trace),
            ("debug", .debug),
            ("info",  .info),
            ("warn",  .warn),
            ("error", .error),
            ("fatal", .fatal),
        ]

        // Guard: every token in the fixture must be covered by this test — no silent gaps.
        let fixtureTokens = Set(levelsDict.keys)
        let testTokens    = Set(levelMapping.map { $0.token })
        XCTAssertEqual(testTokens, fixtureTokens,
                       "Test token set must exactly match the tokens in levels.json")

        // Emit one log per level; use the token string as the body for later lookup.
        for (token, level) in levelMapping {
            Observe.log(level, token)
        }
        await Observe.flush()

        // Poll until all six records are captured.
        await waitUntil(deadline: 3.0) {
            let payloads = await capturing.payloads
            return levelMapping.allSatisfy { (token, _) in
                self.findRecord(body: token, in: payloads) != nil
            }
        }

        let payloads = await capturing.payloads

        for (token, _) in levelMapping {
            guard let (record, _, _) = findRecord(body: token, in: payloads) else {
                XCTFail("Log record for level '\(token)' not found in captured payloads")
                continue
            }
            guard let contractLevel = levelsDict[token] as? [String: Any] else {
                XCTFail("levels.json missing entry for '\(token)'")
                continue
            }

            XCTAssertEqual(
                record["severityNumber"] as? Int,
                contractLevel["severityNumber"] as? Int,
                "severityNumber for '\(token)' must match contract"
            )
            XCTAssertEqual(
                record["severityText"] as? String,
                contractLevel["severityText"] as? String,
                "severityText for '\(token)' must match contract"
            )
        }
    }
}
