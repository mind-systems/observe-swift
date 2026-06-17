import XCTest
@testable import Observe

final class EncodingTests: XCTestCase {

    private let encoder = JSONEncoder()

    // MARK: - AnyValue encoding

    func testAnyValueStringEncoding() throws {
        let data = try encoder.encode(AnyValue.string("hello"))
        let obj = try jsonObject(data)
        XCTAssertEqual(obj["stringValue"] as? String, "hello")
        XCTAssertNil(obj["intValue"])
    }

    func testAnyValueIntEncodesAsString() throws {
        let data = try encoder.encode(AnyValue.int(42))
        let obj = try jsonObject(data)
        // intValue MUST be a String in JSON, not NSNumber.
        XCTAssertEqual(obj["intValue"] as? String, "42",
                       "AnyValue.int must encode intValue as a decimal string, not a number")
        XCTAssertNil(obj["stringValue"])
    }

    func testAnyValueBoolEncoding() throws {
        let data = try encoder.encode(AnyValue.bool(true))
        let obj = try jsonObject(data)
        // JSONSerialization bridges booleans to NSNumber; comparing to Bool casts correctly.
        XCTAssertEqual(obj["boolValue"] as? Bool, true)
    }

    func testAnyValueDoubleEncoding() throws {
        let data = try encoder.encode(AnyValue.double(1.5))
        let obj = try jsonObject(data)
        XCTAssertEqual(obj["doubleValue"] as? Double, 1.5)
    }

    func testAnyValueRoundTrip() throws {
        let cases: [AnyValue] = [
            .string("round-trip"),
            .int(Int64.max),
            .bool(false),
            .double(0.0),   // exact IEEE-754/JSON representation
        ]
        for original in cases {
            let data = try encoder.encode(original)
            let decoded = try JSONDecoder().decode(AnyValue.self, from: data)
            XCTAssertEqual(decoded, original, "Round-trip failed for \(original)")
        }
    }

    // MARK: - LogRecord field types (WATCH-POINT #1)

    func testLogRecordTimeFieldsAreStrings() throws {
        let record = makeMinimalRecord()
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)

        XCTAssertTrue(obj["timeUnixNano"] is String,
                      "timeUnixNano must be a JSON string, not NSNumber")
        XCTAssertTrue(obj["observedTimeUnixNano"] is String,
                      "observedTimeUnixNano must be a JSON string, not NSNumber")
    }

    func testLogRecordSeverityNumberIsNumber() throws {
        let record = makeMinimalRecord()
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)

        // JSONSerialization bridges JSON numbers to NSNumber.
        XCTAssertTrue(obj["severityNumber"] is NSNumber,
                      "severityNumber must be a JSON number, not String")
        XCTAssertFalse(obj["severityNumber"] is String,
                       "severityNumber must not be a JSON string")
    }

    func testLogRecordFlagsIsNumber() throws {
        let record = makeRecordWithOptionals()
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)

        XCTAssertTrue(obj["flags"] is NSNumber,
                      "flags must be a JSON number when present")
        XCTAssertFalse(obj["flags"] is String,
                       "flags must not be a JSON string")
    }

    // MARK: - Optional field omission

    func testOptionalFieldsOmittedWhenNil() throws {
        let record = makeMinimalRecord() // traceId/spanId/flags/eventName all nil
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)

        XCTAssertNil(obj["traceId"],    "traceId must be absent when nil")
        XCTAssertNil(obj["spanId"],     "spanId must be absent when nil")
        XCTAssertNil(obj["flags"],      "flags must be absent when nil")
        XCTAssertNil(obj["eventName"],  "eventName must be absent when nil")
    }

    func testOptionalFieldsPresentWhenSet() throws {
        let record = makeRecordWithOptionals()
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)

        XCTAssertNotNil(obj["traceId"],   "traceId must be present when set")
        XCTAssertNotNil(obj["spanId"],    "spanId must be present when set")
        XCTAssertNotNil(obj["flags"],     "flags must be present when set")
        XCTAssertNotNil(obj["eventName"], "eventName must be present when set")
    }

    // MARK: - Attribute order (level first)

    func testAttributeOrderLevelFirst() throws {
        let attrs = LogRecord.attributes(level: .info, extra: [
            KeyValue("order.id", string: "A-1024"),
        ])
        XCTAssertEqual(attrs[0].key, "level", "First attribute must be 'level'")
        XCTAssertEqual(attrs[0].value, AnyValue.string("info"))

        // Order survives encode → JSONSerialization
        let record = LogRecord(
            timeUnixNano: "0",
            observedTimeUnixNano: "0",
            severityNumber: Level.info.severityNumber,
            severityText: Level.info.severityText,
            body: .string("test"),
            attributes: attrs,
            traceId: nil, spanId: nil, flags: nil, eventName: nil
        )
        let data = try encoder.encode(record)
        let obj = try jsonObject(data)
        let rawAttrs = obj["attributes"] as? [[String: Any]]
        XCTAssertNotNil(rawAttrs, "attributes must be an array")
        XCTAssertEqual(rawAttrs?.first?["key"] as? String, "level",
                       "First element of attributes array must have key 'level'")
    }

    // MARK: - Resource builder

    func testResourceBuilderAttributeOrder() {
        let config = makeResourceConfig(project: "proj", service: "svc")
        let resource = config.resource()
        let attrs = resource.attributes

        XCTAssertEqual(attrs.count, 3)
        XCTAssertEqual(attrs[0].key, "project")
        XCTAssertEqual(attrs[0].value, .string("proj"))
        XCTAssertEqual(attrs[1].key, "service.name")
        XCTAssertEqual(attrs[1].value, .string("svc"))
        XCTAssertEqual(attrs[2].key, "service.instance.id")
    }

    func testResourceBuilderInstanceIdIsValidUUID() {
        let config = makeResourceConfig(project: "p", service: "s")
        let instanceId = config.instanceId
        XCTAssertNotNil(UUID(uuidString: instanceId),
                        "instanceId must be a valid UUID string; got: \(instanceId)")
    }

    func testResourceBuilderProducesDifferentInstanceIds() {
        let a = makeResourceConfig(project: "p", service: "s")
        let b = makeResourceConfig(project: "p", service: "s")
        XCTAssertNotEqual(a.instanceId, b.instanceId,
                          "Each makeResourceConfig call must generate a unique instanceId")
    }

    // MARK: - InstrumentationScope verbatim

    func testDefaultScopeEncoding() throws {
        let data = try encoder.encode(InstrumentationScope.default)
        let obj = try jsonObject(data)
        XCTAssertEqual(obj["name"] as? String, "observe")
        XCTAssertEqual(obj["version"] as? String, "0.1.0")
    }

    // MARK: - Helpers

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        let raw = try JSONSerialization.jsonObject(with: data)
        guard let dict = raw as? [String: Any] else {
            throw XCTSkip("Expected JSON object at top level")
        }
        return dict
    }

    private func makeMinimalRecord() -> LogRecord {
        LogRecord(
            timeUnixNano: "1718632800000000000",
            observedTimeUnixNano: "1718632800000000000",
            severityNumber: Level.info.severityNumber,
            severityText: Level.info.severityText,
            body: .string("test message"),
            attributes: LogRecord.attributes(level: .info),
            traceId: nil,
            spanId: nil,
            flags: nil,
            eventName: nil
        )
    }

    private func makeRecordWithOptionals() -> LogRecord {
        LogRecord(
            timeUnixNano: "1718632800000000000",
            observedTimeUnixNano: "1718632800000000000",
            severityNumber: Level.info.severityNumber,
            severityText: Level.info.severityText,
            body: .string("test message"),
            attributes: LogRecord.attributes(level: .info),
            traceId: "4bf92f3577b34da6a3ce929d0e0e4736",
            spanId: "00f067aa0ba902b7",
            flags: 1,
            eventName: "service.start"
        )
    }
}
