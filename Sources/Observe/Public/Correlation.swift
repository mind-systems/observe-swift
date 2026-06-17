public extension Observe {
    /// Opens a trace scope for the duration of `body`, minting a new span context and
    /// binding it ambiently so all logs emitted inside inherit its `traceId`/`spanId`.
    ///
    /// Delegates to the internal `withSpanInternal` — renamed to avoid an infinite
    /// recursion trap caused by the module name / namespace name collision (decision #8).
    @discardableResult
    static func withSpan<T: Sendable>(
        _ name: String? = nil,
        _ body: @Sendable () async throws -> T
    ) async rethrows -> T {
        try await withSpanInternal(name, body)
    }

    /// Writes the active trace context into `carrier` as a W3C `traceparent` header.
    ///
    /// A no-op when no span is active.
    static func inject(into carrier: inout some Carrier) {
        injectInternal(&carrier)
    }

    /// Parses the W3C `traceparent` header from `carrier` and returns a `TraceContext`,
    /// or `nil` if the header is absent or malformed.
    static func extract(from carrier: some Carrier) -> TraceContext? {
        extractInternal(carrier)
    }

    /// Binds `ctx` as the active trace context for the duration of `body` (async).
    ///
    /// Useful for binding an inbound context obtained from `Observe.extract` so that
    /// downstream logs in the same structured task tree share the trace.
    @discardableResult
    static func withContext<T: Sendable>(
        _ ctx: TraceContext,
        _ body: @Sendable () async throws -> T
    ) async rethrows -> T {
        try await runWithContext(ctx, body)
    }

    /// Binds `ctx` as the active trace context for the duration of `body` (sync).
    ///
    /// Synchronous counterpart to the async overload — useful when the caller is not
    /// in an async context (e.g. a middleware synchronous dispatch point).
    @discardableResult
    static func withContext<T>(
        _ ctx: TraceContext,
        _ body: () throws -> T
    ) rethrows -> T {
        try runWithContext(ctx, body)
    }
}
