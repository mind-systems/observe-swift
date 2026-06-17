import XCTest
@testable import Observe

final class PropagationTests: XCTestCase {

    // Fixed context used across most tests.
    private let ctx = TraceContext(
        traceId: "0af7651916cd43dd8448eb211c80319c",
        spanId: "b7ad6b7169203331",
        traceFlags: 1
    )

    // MARK: – Inject format

    func testInjectExactFormat() {
        var carrier = DictionaryCarrier()
        runWithContext(ctx) { injectInternal(&carrier) }
        XCTAssertEqual(
            carrier.storage["traceparent"],
            "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"
        )
    }

    func testInjectFlagsZeroPadsToTwoChars() {
        let c = TraceContext(traceId: ctx.traceId, spanId: ctx.spanId, traceFlags: 0)
        var carrier = DictionaryCarrier()
        runWithContext(c) { injectInternal(&carrier) }
        XCTAssertTrue(carrier.storage["traceparent"]?.hasSuffix("-00") == true,
                      "flags=0 must serialize as '00'")
    }

    func testInjectFlags255() {
        let c = TraceContext(traceId: ctx.traceId, spanId: ctx.spanId, traceFlags: 255)
        var carrier = DictionaryCarrier()
        runWithContext(c) { injectInternal(&carrier) }
        XCTAssertTrue(carrier.storage["traceparent"]?.hasSuffix("-ff") == true,
                      "flags=255 must serialize as 'ff'")
    }

    // MARK: – Inject no-op without active context

    func testInjectIsNoopWithoutContext() {
        var carrier = DictionaryCarrier()
        injectInternal(&carrier)  // called outside any runWithContext scope
        XCTAssertNil(carrier.get("traceparent"),
                     "inject must be a no-op when no context is active")
    }

    // MARK: – Round-trip

    func testRoundTrip() {
        var carrier = DictionaryCarrier()
        runWithContext(ctx) { injectInternal(&carrier) }
        let extracted = extractInternal(carrier)
        XCTAssertEqual(extracted, ctx)
    }

    // MARK: – Host binding pattern (extract does not bind; host calls runWithContext)

    func testHostBindingPattern() {
        var carrier = DictionaryCarrier()
        runWithContext(ctx) { injectInternal(&carrier) }
        let ext = extractInternal(carrier)!
        runWithContext(ext) {
            XCTAssertEqual(getActiveContext(), ext)
        }
        // Outside the scope the context is gone.
        XCTAssertNil(getActiveContext())
    }

    // MARK: – Carrier-agnosticism: same value through a second carrier type

    func testSameValueServesSecondCarrierType() {
        // Simulate a reference-type carrier (e.g. gRPC metadata).
        final class MetadataCarrier: Carrier {
            var storage: [String: String] = [:]
            func get(_ key: String) -> String? { storage[key] }
            // Non-mutating `set` satisfies the `mutating func set` protocol requirement
            // for reference types — classes are more permissive than the constraint.
            func set(_ key: String, _ value: String) { storage[key] = value }
        }

        // Inject into the dictionary carrier first.
        var dictCarrier = DictionaryCarrier()
        runWithContext(ctx) { injectInternal(&dictCarrier) }
        let header = dictCarrier.storage["traceparent"]!

        // Feed the same header value into the reference-type carrier and round-trip.
        let meta = MetadataCarrier()
        meta.set("traceparent", header)
        let extracted = extractInternal(meta)
        XCTAssertEqual(extracted, ctx, "same traceparent value must round-trip through MetadataCarrier")
    }

    // MARK: – Malformed → nil, never throws

    func testMissingHeaderYieldsNil() {
        let carrier = DictionaryCarrier()
        XCTAssertNil(extractInternal(carrier))
    }

    func testMalformedHeadersYieldNil() {
        let malformed: [(String, String)] = [
            // wrong arity
            ("3-field string",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331"),
            ("5-field string",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01-extra"),
            // bad version
            ("version 01",
             "01-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"),
            ("version ff",
             "ff-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01"),
            // traceId wrong length
            ("traceId 31 chars",
             "00-0af7651916cd43dd8448eb211c80319-b7ad6b7169203331-01"),
            ("traceId 33 chars",
             "00-0af7651916cd43dd8448eb211c80319cd-b7ad6b7169203331-01"),
            // spanId wrong length
            ("spanId 15 chars",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b716920333-01"),
            ("spanId 17 chars",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b71692033310-01"),
            // non-hex char (g is out of 0-9a-f)
            ("non-hex char g in traceId",
             "00-0af7651916cd43dd8448eb211c80319g-b7ad6b7169203331-01"),
            // uppercase hex (W3C mandates lowercase; decision #3)
            ("uppercase traceId",
             "00-0AF7651916CD43DD8448EB211C80319C-b7ad6b7169203331-01"),
            ("uppercase spanId",
             "00-0af7651916cd43dd8448eb211c80319c-B7AD6B7169203331-01"),
            // empty field (omittingEmptySubsequences: false catches this)
            ("empty traceId field",
             "00--b7ad6b7169203331-01"),
            // all-zero traceId
            ("all-zero traceId",
             "00-\(String(repeating: "0", count: 32))-b7ad6b7169203331-01"),
            // all-zero spanId
            ("all-zero spanId",
             "00-0af7651916cd43dd8448eb211c80319c-\(String(repeating: "0", count: 16))-01"),
            // bad flags
            ("flags 1 char",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-1"),
            ("flags non-hex zz",
             "00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-zz"),
        ]

        for (label, value) in malformed {
            let carrier = DictionaryCarrier(["traceparent": value])
            let result = extractInternal(carrier)
            XCTAssertNil(result, "Expected nil for case '\(label)': \(value)")
        }
    }
}
