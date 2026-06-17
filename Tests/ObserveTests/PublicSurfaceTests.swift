import XCTest
import Observe

/// Compile-time verification that the SDK's public surface is reachable without
/// `@testable import`. A test that compiles proves the consumer path is fully public.
///
/// No `@testable` — internal symbols are off-limits here by design.
final class PublicSurfaceTests: XCTestCase {

    override func tearDown() async throws {
        await Observe.shutdown()
    }

    // MARK: - Public type reachability

    func testPublicTypesReachable() {
        // Level cases
        _ = Level.trace
        _ = Level.debug
        _ = Level.info
        _ = Level.warn
        _ = Level.error
        _ = Level.fatal

        // ObserveError cases
        _ = ObserveError.alreadyInitialized
        _ = ObserveError.reservedAttributeOverridden("key")

        // InitOptions — hand-written public init with defaults
        let opts = InitOptions(
            project: "p",
            service: "s",
            endpoint: URL(string: "http://localhost:3100")!
        )
        _ = opts.project
        _ = opts.service
        _ = opts.endpoint
        _ = (opts.exporter as (any Exporter)?)
        _ = opts.batch
        _ = opts.onError

        // DictionaryCarrier — public init + public members
        var carrier = DictionaryCarrier()
        carrier.set("k", "v")
        _ = carrier.get("k")
        _ = carrier.storage
    }

    // MARK: - Static method reachability (compile + safe no-op pre-init)

    func testPublicMethodsReachable() {
        // log, flush, shutdown are reachable; pre-init calls are safe no-ops.
        Observe.log(.info, "surface-check")
        Observe.log(.warn, "with-attrs", attrs: ["k": "v"])
    }

    func testFlushAndShutdownReachable() async {
        await Observe.flush()
        await Observe.shutdown()
    }

    // MARK: - TraceContext reachable via extract

    func testTraceContextReachableViaExtract() {
        let ctx: TraceContext? = Observe.extract(from: DictionaryCarrier())
        XCTAssertNil(ctx, "extract from empty carrier must return nil")
    }

    // MARK: - inject / extract round-trip through public API

    func testInjectExtractRoundTrip() async {
        var carrier = DictionaryCarrier()
        await Observe.withSpan {
            Observe.inject(into: &carrier)
        }
        let extracted = Observe.extract(from: carrier)
        XCTAssertNotNil(extracted, "extract must return a TraceContext after inject inside a span")

        if let ctx = extracted {
            XCTAssertEqual(ctx.traceId.count, 32, "traceId must be 32 chars")
            XCTAssertEqual(ctx.spanId.count, 16,  "spanId must be 16 chars")
            XCTAssertEqual(ctx.traceFlags, 1,     "root span traceFlags must be 1")
            // Public fields are readable
            _ = ctx.traceId
            _ = ctx.spanId
            _ = ctx.traceFlags
        }
    }

    // MARK: - withContext (async) reachable

    func testWithContextAsyncReachable() async {
        // Get a context via inject/extract to avoid needing a public TraceContext init.
        var carrier = DictionaryCarrier()
        await Observe.withSpan { Observe.inject(into: &carrier) }
        guard let ctx = Observe.extract(from: carrier) else {
            XCTFail("extract must succeed after inject inside a span")
            return
        }
        let result: String = await Observe.withContext(ctx) { "bound" }
        XCTAssertEqual(result, "bound")
    }

    // MARK: - withContext (sync) reachable

    func testWithContextSyncReachable() async {
        var carrier = DictionaryCarrier()
        await Observe.withSpan { Observe.inject(into: &carrier) }
        guard let ctx = Observe.extract(from: carrier) else {
            XCTFail("extract must succeed")
            return
        }
        let result: String = Observe.withContext(ctx) { "sync-bound" }
        XCTAssertEqual(result, "sync-bound")
    }
}
