/// A pure-data value representing a single trace span, returned by `startSpanInternal`
/// and the public `Observe.startSpan()`.
///
/// Carries the W3C identifiers for the span — `traceId`, `spanId`, the optional
/// `parentSpanId` (nil for root spans), and `traceFlags`. No lifecycle methods, no
/// `end()`, no unmanaged resource — the value is safe to pass across concurrency
/// boundaries, store, and discard freely.
///
/// In v0 there is no span export; the span value is used solely to carry context for
/// `withSpan(span:)` and to let call sites inspect ids before binding.
public struct Span: Sendable, Equatable {
    public let traceId: String
    public let spanId: String
    public let parentSpanId: String?
    public let traceFlags: Int
}

/// Mints a new `Span`, inheriting the active context when one is present.
///
/// **Root vs. nested:** when called outside any active context a fresh `traceId` is
/// minted (`parentSpanId == nil`, `traceFlags == 1`). When called inside an existing
/// `withSpan` scope the outer `traceId` is inherited, `parentSpanId` is set to the
/// outer `spanId`, and a fresh `spanId` is minted.
///
/// **`name` is reserved:** accepted for API shape compatibility with the planned
/// Tempo span-export milestone but is not yet recorded.
///
/// - Parameter name: Span name — accepted but not yet recorded (reserved for span export).
/// - Returns: A freshly minted `Span`.
func startSpanInternal(_ name: String? = nil) -> Span {
    _ = name
    let parent = getActiveContext()
    if let parent {
        return Span(
            traceId: parent.traceId,
            spanId: newSpanId(),
            parentSpanId: parent.spanId,
            traceFlags: parent.traceFlags
        )
    } else {
        return Span(
            traceId: newTraceId(),
            spanId: newSpanId(),
            parentSpanId: nil,
            traceFlags: 1
        )
    }
}

/// Opens a trace scope for the duration of `body`, minting a new span context and
/// binding it ambiently so all logs emitted inside inherit its `traceId`/`spanId`.
///
/// **Root vs. nested:** when called outside any active context a fresh `traceId` is
/// minted (a root span). When called inside an existing `withSpan` scope the outer
/// `traceId` is inherited and only `spanId` is fresh — the entire span tree shares
/// one trace. `traceFlags` defaults to `1` (sampled) for root spans and is inherited
/// unchanged from the parent for nested spans. There is no sampling logic in v0; the
/// flag is a fixed convention.
///
/// **`name` is reserved:** accepted for API shape compatibility with the planned
/// Tempo span-export milestone but is not yet recorded. The parameter will be used
/// once span lifecycle (start time, end time, status) is added.
///
/// **`Task.detached` carve-out:** a detached task spawned inside `body` does NOT
/// inherit the span context — it sees `nil`. This is the `@TaskLocal` carve-out
/// inherited from `runWithContext`. Use `inject`/`extract` to propagate context
/// across detached-task boundaries explicitly.
///
/// - Parameters:
///   - name: Span name — accepted but not yet recorded (reserved for span export).
///   - body: The async work to execute within this span's context.
/// - Returns: The value returned by `body`.
@discardableResult
func withSpanInternal<T: Sendable>(
    _ name: String? = nil,
    _ body: @Sendable () async throws -> T
) async rethrows -> T {
    let span = startSpanInternal(name)
    let ctx = TraceContext(traceId: span.traceId, spanId: span.spanId, traceFlags: span.traceFlags)
    return try await runWithContext(ctx, body)
}

/// Binds an already-minted `span` as the active trace context for the duration of `body`.
///
/// Allows decoupling span creation (`startSpan`) from the scope that activates it
/// (`withSpan(span:)`). The ambient context visible inside `body` reflects the span's
/// `traceId`, `spanId`, and `traceFlags`; `parentSpanId` is not carried into the
/// ambient slot (matching the observe-js behaviour).
///
/// - Parameters:
///   - span: A `Span` previously returned by `startSpanInternal` / `Observe.startSpan()`.
///   - body: The async work to execute within this span's context.
/// - Returns: The value returned by `body`.
@discardableResult
func withSpanInternal<T: Sendable>(
    _ span: Span,
    _ body: @Sendable () async throws -> T
) async rethrows -> T {
    let ctx = TraceContext(traceId: span.traceId, spanId: span.spanId, traceFlags: span.traceFlags)
    return try await runWithContext(ctx, body)
}
