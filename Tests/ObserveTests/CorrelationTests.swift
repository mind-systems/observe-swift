import XCTest
@testable import Observe

final class CorrelationTests: XCTestCase {

    // MARK: - hex16 zero-padding (deterministic)

    /// Directly pins the leading-zero bug: hex16 must always produce exactly 16 chars.
    func testHex16ZeroPadding() {
        XCTAssertEqual(hex16(1),    "0000000000000001")
        XCTAssertEqual(hex16(0xff), "00000000000000ff")
        XCTAssertEqual(hex16(0),    "0000000000000000")
    }

    // MARK: - Id length (1000 iterations also exercises the zero-padding path)

    func testTraceIdLength() {
        for _ in 0..<1000 {
            XCTAssertEqual(newTraceId().count, 32, "traceId must be exactly 32 chars")
        }
    }

    func testSpanIdLength() {
        for _ in 0..<1000 {
            XCTAssertEqual(newSpanId().count, 16, "spanId must be exactly 16 chars")
        }
    }

    // MARK: - Lowercase hex only

    func testTraceIdLowercaseHex() {
        let valid = Set("0123456789abcdef")
        for _ in 0..<100 {
            let id = newTraceId()
            XCTAssertEqual(id, id.lowercased(), "traceId must already be lowercase")
            XCTAssertTrue(id.allSatisfy { valid.contains($0) },
                          "traceId contains non-hex char: \(id)")
        }
    }

    func testSpanIdLowercaseHex() {
        let valid = Set("0123456789abcdef")
        for _ in 0..<100 {
            let id = newSpanId()
            XCTAssertEqual(id, id.lowercased(), "spanId must already be lowercase")
            XCTAssertTrue(id.allSatisfy { valid.contains($0) },
                          "spanId contains non-hex char: \(id)")
        }
    }

    // MARK: - Never all-zero

    func testTraceIdNeverAllZero() {
        let allZero = String(repeating: "0", count: 32)
        for _ in 0..<1000 {
            XCTAssertNotEqual(newTraceId(), allZero, "all-zero traceId is invalid per W3C")
        }
    }

    func testSpanIdNeverAllZero() {
        let allZero = String(repeating: "0", count: 16)
        for _ in 0..<1000 {
            XCTAssertNotEqual(newSpanId(), allZero, "all-zero spanId is invalid per W3C")
        }
    }

    // MARK: - Uniqueness

    func testTraceIdUniqueness() {
        var seen = Set<String>()
        for _ in 0..<2000 {
            let id = newTraceId()
            XCTAssertFalse(seen.contains(id), "Duplicate traceId: \(id)")
            seen.insert(id)
        }
    }

    func testSpanIdUniqueness() {
        var seen = Set<String>()
        for _ in 0..<2000 {
            let id = newSpanId()
            XCTAssertFalse(seen.contains(id), "Duplicate spanId: \(id)")
            seen.insert(id)
        }
    }

    // MARK: - Root span mints a trace

    /// Outside any scope `withSpan` must mint a valid root context with `traceFlags == 1`,
    /// and after the scope `getActiveContext()` must return `nil`.
    func testRootSpanMintsTrace() async {
        let ctx = await withSpanInternal { getActiveContext() }
        XCTAssertNotNil(ctx)
        XCTAssertEqual(ctx?.traceId.count, 32, "Root traceId must be 32 chars")
        XCTAssertEqual(ctx?.spanId.count, 16, "Root spanId must be 16 chars")
        XCTAssertEqual(ctx?.traceFlags, 1, "Root span must have traceFlags == 1 (sampled)")
        XCTAssertNil(getActiveContext(), "Context must be nil after withSpan exits")
    }

    // MARK: - Nested span inherits trace, forks span, inherits flags

    /// Inner `withSpan` must reuse the outer `traceId` and `traceFlags` but mint a new
    /// `spanId`. After the inner scope the parent context must be visible again.
    func testNestedSpanInheritsTraceForksSpanInheritsFlags() async {
        await withSpanInternal {
            let outer = getActiveContext()
            XCTAssertNotNil(outer)

            await withSpanInternal {
                let inner = getActiveContext()
                XCTAssertNotNil(inner)
                XCTAssertEqual(
                    inner?.traceId, outer?.traceId,
                    "Nested span must inherit the parent traceId"
                )
                XCTAssertNotEqual(
                    inner?.spanId, outer?.spanId,
                    "Nested span must mint a fresh spanId"
                )
                XCTAssertEqual(
                    inner?.traceFlags, outer?.traceFlags,
                    "Nested span must inherit traceFlags unchanged"
                )
            }

            XCTAssertEqual(
                getActiveContext(), outer,
                "After inner scope exits, parent context must be restored"
            )
        }
        XCTAssertNil(getActiveContext(), "Context must be nil after all spans exit")
    }

    // MARK: - Task.detached carve-out inside a span

    /// A `Task.detached` spawned inside `withSpan` must see `nil` — this re-confirms
    /// the `@TaskLocal` carve-out documented on `withSpan` and `runWithContext`.
    func testDetachedTaskInsideSpanSeesNil() async {
        await withSpanInternal {
            let detachedCtx = await Task.detached { getActiveContext() }.value
            XCTAssertNil(
                detachedCtx,
                "Task.detached must NOT inherit the span context — expected @TaskLocal carve-out"
            )
        }
    }

    // MARK: - startSpanInternal: root span

    /// Outside any scope `startSpanInternal()` must mint a root span: no `parentSpanId`,
    /// fresh 32/16-char ids, `traceFlags == 1`.
    func testStartSpanInternalRoot() {
        let span = startSpanInternal()
        XCTAssertEqual(span.traceId.count, 32,  "root traceId must be 32 chars")
        XCTAssertEqual(span.spanId.count, 16,   "root spanId must be 16 chars")
        XCTAssertEqual(span.traceFlags, 1,       "root span must have traceFlags == 1")
        XCTAssertNil(span.parentSpanId,          "root span must have no parentSpanId")
        XCTAssertNil(getActiveContext(),          "startSpanInternal must not bind ambient context")
    }

    // MARK: - startSpanInternal: nested inherits trace and forks span

    /// Inside a `withSpanInternal` scope, `startSpanInternal()` must inherit the active
    /// `traceId`, set `parentSpanId` to the active `spanId`, and mint a fresh `spanId`.
    func testStartSpanInternalNestedInheritsTrace() async {
        await withSpanInternal {
            let outer = getActiveContext()
            XCTAssertNotNil(outer)

            let inner = startSpanInternal()
            XCTAssertEqual(inner.traceId, outer?.traceId,
                           "nested startSpan must inherit the parent traceId")
            XCTAssertNotEqual(inner.spanId, outer?.spanId,
                              "nested startSpan must mint a fresh spanId")
            XCTAssertEqual(inner.parentSpanId, outer?.spanId,
                           "nested startSpan must set parentSpanId to the outer spanId")
            XCTAssertEqual(inner.traceFlags, outer?.traceFlags,
                           "nested startSpan must inherit traceFlags")
        }
    }

    // MARK: - Two root startSpanInternal calls produce distinct traceIds

    func testStartSpanInternalTwoRootsDistinctTraceIds() {
        let a = startSpanInternal()
        let b = startSpanInternal()
        XCTAssertNotEqual(a.traceId, b.traceId,
                          "two root startSpan calls must produce distinct traceIds")
    }

    // MARK: - withSpanInternal(span:) binds the same context as startSpan

    /// `withSpanInternal(span:)` must make the span's `traceId`/`spanId` visible as the
    /// active context, so `startSpan` + `withSpan(span:)` is equivalent to `withSpan`.
    func testWithSpanInternalSpanOverloadBindsContext() async {
        let span = startSpanInternal()
        await withSpanInternal(span) {
            let ctx = getActiveContext()
            XCTAssertNotNil(ctx)
            XCTAssertEqual(ctx?.traceId, span.traceId,
                           "bound context must carry the span's traceId")
            XCTAssertEqual(ctx?.spanId, span.spanId,
                           "bound context must carry the span's spanId")
            XCTAssertEqual(ctx?.traceFlags, span.traceFlags,
                           "bound context must carry the span's traceFlags")
        }
        XCTAssertNil(getActiveContext(), "context must be nil after withSpanInternal(span:) exits")
    }
}
