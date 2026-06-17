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
    let parent = getActiveContext()
    let traceId = parent?.traceId ?? newTraceId()
    let flags = parent?.traceFlags ?? 1
    let ctx = TraceContext(traceId: traceId, spanId: newSpanId(), traceFlags: flags)
    return try await runWithContext(ctx, body)
}
