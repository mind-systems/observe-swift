import XCTest
@testable import Observe

// MARK: - Helpers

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

private actor ErrorBox {
    private(set) var errors: [Error] = []
    func append(_ error: Error) { errors.append(error) }
}

// MARK: - Tests

final class PublicAPITests: XCTestCase {

    private var spy: SpyExporter!

    override func setUp() async throws {
        spy = SpyExporter()
    }

    override func tearDown() async throws {
        await Observe.shutdown()
    }

    private func defaultOptions(
        onError: (@Sendable (Error) -> Void)? = nil
    ) -> InitOptions {
        InitOptions(
            project: "test",
            service: "public-api-tests",
            endpoint: URL(string: "http://localhost:3100")!,
            exporter: spy,
            batch: BatcherConfig(maxBatch: 100, maxQueue: 2048, interval: .milliseconds(50)),
            onError: onError
        )
    }

    private func allRecords() async -> [LogRecord] {
        let bodies = await spy.bodies
        let decoder = JSONDecoder()
        return bodies.flatMap { data -> [LogRecord] in
            guard let envelope = try? decoder.decode(ExportLogsServiceRequest.self, from: data) else { return [] }
            return envelope.resourceLogs.first?.scopeLogs.first?.logRecords ?? []
        }
    }

    private func allResourceAttrs() async -> [KeyValue] {
        let bodies = await spy.bodies
        let decoder = JSONDecoder()
        for data in bodies {
            if let envelope = try? decoder.decode(ExportLogsServiceRequest.self, from: data),
               let rl = envelope.resourceLogs.first {
                return rl.resource.attributes
            }
        }
        return []
    }

    // MARK: - service.start shape

    func testServiceStartShape() async throws {
        Observe.start(defaultOptions())

        await waitUntil {
            await self.allRecords().contains(where: { $0.eventName == "service.start" })
        }

        let records = await allRecords()
        guard let record = records.first(where: { $0.eventName == "service.start" }) else {
            XCTFail("service.start record not found in exported payloads")
            return
        }

        // Severity single-sourced from Level.info
        XCTAssertEqual(record.severityNumber, Level.info.severityNumber,
                       "severityNumber must match Level.info")
        XCTAssertEqual(record.severityText, Level.info.severityText,
                       "severityText must match Level.info")

        // Body
        XCTAssertEqual(record.body, .string("service.start"))

        // Attributes: level first, then event.name
        XCTAssertEqual(record.attributes.count, 2)
        XCTAssertEqual(record.attributes[0], KeyValue("level", string: "info"),
                       "First attribute must be 'level: info'")
        XCTAssertEqual(record.attributes[1], KeyValue("event.name", string: "service.start"),
                       "Second attribute must be 'event.name: service.start'")

        // Not stamped with a trace (matches fixture shape)
        XCTAssertNil(record.traceId)
        XCTAssertNil(record.spanId)
        XCTAssertNil(record.flags)

        // timeUnixNano is a non-empty decimal-nanosecond string
        XCTAssertFalse(record.timeUnixNano.isEmpty)
        XCTAssertNotNil(UInt64(record.timeUnixNano),
                        "timeUnixNano '\(record.timeUnixNano)' must be a valid decimal UInt64")

        // Resource: project / service.name / service.instance.id (valid UUID)
        let resAttrs = await allResourceAttrs()
        let projectAttr    = resAttrs.first(where: { $0.key == "project" })
        let serviceNameAttr = resAttrs.first(where: { $0.key == "service.name" })
        let instanceIdAttr  = resAttrs.first(where: { $0.key == "service.instance.id" })

        XCTAssertEqual(projectAttr?.value, .string("test"))
        XCTAssertEqual(serviceNameAttr?.value, .string("public-api-tests"))
        if case .string(let id) = instanceIdAttr?.value {
            XCTAssertNotNil(UUID(uuidString: id),
                            "service.instance.id '\(id)' must be a valid UUID")
        } else {
            XCTFail("service.instance.id must be a string attribute")
        }
    }

    // MARK: - log shape + no context

    func testLogShapeNoContext() async throws {
        Observe.start(defaultOptions())
        await waitUntil { await self.allRecords().count >= 1 }

        Observe.log(.warn, "hello", attrs: ["order.id": "A-1024"])

        await waitUntil {
            await self.allRecords().contains(where: { $0.body == .string("hello") })
        }

        let records = await allRecords()
        guard let record = records.first(where: { $0.body == .string("hello") }) else {
            XCTFail("log record for 'hello' not found")
            return
        }

        XCTAssertEqual(record.severityNumber, Level.warn.severityNumber)
        XCTAssertEqual(record.severityText, Level.warn.severityText)
        // 'level' must be the first attribute
        XCTAssertEqual(record.attributes.first, KeyValue("level", string: "warn"),
                       "First attribute must be 'level: warn'")
        // order.id present
        XCTAssertTrue(
            record.attributes.contains(where: { $0.key == "order.id" && $0.value == .string("A-1024") }),
            "order.id attribute must be present"
        )
        // No trace context outside a span
        XCTAssertNil(record.traceId,  "traceId must be nil outside any span")
        XCTAssertNil(record.spanId,   "spanId must be nil outside any span")
        XCTAssertNil(record.flags,    "flags must be nil outside any span")
    }

    // MARK: - Trace stamping

    func testTraceStamping() async throws {
        Observe.start(defaultOptions())
        await waitUntil { await self.allRecords().count >= 1 }

        await Observe.withSpan { Observe.log(.info, "in span") }

        await waitUntil {
            await self.allRecords().contains(where: { $0.body == .string("in span") })
        }

        let records = await allRecords()
        guard let record = records.first(where: { $0.body == .string("in span") }) else {
            XCTFail("in-span log record not found")
            return
        }
        guard let traceId = record.traceId,
              let spanId  = record.spanId,
              let flags   = record.flags else {
            XCTFail("Record inside withSpan must carry traceId, spanId, and flags")
            return
        }

        let hexChars = Set("0123456789abcdef")
        XCTAssertEqual(traceId.count, 32, "traceId must be 32 hex chars")
        XCTAssertTrue(traceId.allSatisfy { hexChars.contains($0) },
                      "traceId must be lowercase hex")
        XCTAssertEqual(spanId.count, 16, "spanId must be 16 hex chars")
        XCTAssertTrue(spanId.allSatisfy { hexChars.contains($0) },
                      "spanId must be lowercase hex")
        XCTAssertEqual(flags, 1, "Root span traceFlags must be 1 (sampled)")
    }

    // MARK: - Reserved 'level' key

    func testReservedLevelKey() async throws {
        let box = ErrorBox()
        let onError: @Sendable (Error) -> Void = { e in Task { await box.append(e) } }

        Observe.start(defaultOptions(onError: onError))
        await waitUntil { await self.allRecords().count >= 1 }

        Observe.log(.info, "m", attrs: ["level": "bogus"])

        await waitUntil {
            await self.allRecords().contains(where: { $0.body == .string("m") })
        }

        let records = await allRecords()
        guard let record = records.first(where: { $0.body == .string("m") }) else {
            XCTFail("log record for 'm' not found")
            return
        }

        // SDK-managed 'level' wins; 'bogus' is dropped
        XCTAssertEqual(record.attributes.first, KeyValue("level", string: "info"),
                       "SDK canonical level attribute must win over caller-supplied 'level'")
        // Exactly one 'level' attribute
        let levelAttrs = record.attributes.filter { $0.key == "level" }
        XCTAssertEqual(levelAttrs.count, 1, "Must have exactly one 'level' attribute")

        // onError must be called with reservedAttributeOverridden
        await waitUntil { await box.errors.count >= 1 }
        let errors = await box.errors
        XCTAssertEqual(errors.count, 1)
        if let err = errors.first as? ObserveError,
           case .reservedAttributeOverridden(let key) = err {
            XCTAssertEqual(key, "level")
        } else {
            XCTFail("Expected ObserveError.reservedAttributeOverridden(\"level\"), got \(String(describing: errors.first))")
        }
    }

    // MARK: - Attrs type conversion

    func testAttrsTypeConversion() async throws {
        Observe.start(defaultOptions())
        await waitUntil { await self.allRecords().count >= 1 }

        Observe.log(.info, "types", attrs: ["s": "x", "i": 7, "b": true, "d": 1.5])

        await waitUntil {
            await self.allRecords().contains(where: { $0.body == .string("types") })
        }

        let records = await allRecords()
        guard let record = records.first(where: { $0.body == .string("types") }) else {
            XCTFail("'types' record not found")
            return
        }

        let attrDict = Dictionary(uniqueKeysWithValues: record.attributes.map { ($0.key, $0.value) })
        XCTAssertEqual(attrDict["s"], .string("x"),       "String must encode as stringValue")
        XCTAssertEqual(attrDict["i"], .int(7),            "Int must encode as intValue")
        XCTAssertEqual(attrDict["b"], .bool(true),        "Bool must not be coerced to Int")
        XCTAssertEqual(attrDict["d"], .double(1.5),       "Double must encode as doubleValue")
    }

    // MARK: - Pre-init safety

    func testPreInitSafety() async throws {
        // All three must be safe no-ops before start.
        Observe.log(.error, "pre-init")
        await Observe.flush()
        await Observe.shutdown()

        let count = await spy.totalRecords
        XCTAssertEqual(count, 0, "No records must be exported when called before start")
    }

    // MARK: - Idempotent init

    func testIdempotentInit() async throws {
        let box = ErrorBox()
        let onError: @Sendable (Error) -> Void = { e in Task { await box.append(e) } }

        Observe.start(defaultOptions(onError: onError))
        // Wait for the first service.start to be exported
        await waitUntil {
            await self.allRecords().contains(where: { $0.eventName == "service.start" })
        }

        // Second start — must be a no-op; onError receives alreadyInitialized
        Observe.start(defaultOptions(onError: onError))

        await waitUntil { await box.errors.count >= 1 }

        let errors = await box.errors
        XCTAssertEqual(errors.count, 1)
        if let err = errors.first as? ObserveError, case .alreadyInitialized = err {
            // correct
        } else {
            XCTFail("Expected ObserveError.alreadyInitialized, got \(String(describing: errors.first))")
        }

        // Exactly one service.start record across all exported payloads
        let serviceStarts = await allRecords().filter { $0.eventName == "service.start" }
        XCTAssertEqual(serviceStarts.count, 1, "Exactly one service.start must be emitted")
    }
}
