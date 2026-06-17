public extension Observe {
    /// Mints a new `Span`, inheriting the active context when one is present.
    ///
    /// Returns a pure-data value with no lifecycle — no `end()`, no unmanaged resource,
    /// no export in v0. When called outside any active context a root span is minted
    /// (`parentSpanId == nil`, `traceFlags == 1`). When called inside a `withSpan` scope
    /// the outer `traceId` is inherited and `parentSpanId` is set to the outer `spanId`.
    ///
    /// Use `withSpan(span:)` to bind the returned span as the active context for a scope,
    /// or use it solely to read the ids before binding elsewhere.
    ///
    /// **`name` is reserved:** accepted for API shape compatibility with the planned
    /// Tempo span-export milestone but is not yet recorded.
    ///
    /// - Parameter name: Span name — accepted but not yet recorded (reserved for span export).
    /// - Returns: A freshly minted `Span`.
    static func startSpan(_ name: String? = nil) -> Span {
        startSpanInternal(name)
    }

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

    /// Binds an already-minted `span` as the active trace context for the duration of `body`.
    ///
    /// Allows decoupling span creation (`startSpan`) from the scope that activates it.
    /// The ambient context inside `body` reflects the span's `traceId`, `spanId`, and
    /// `traceFlags`. Combine with `startSpan()` when you need to capture the span value
    /// before entering the scope.
    ///
    /// - Parameters:
    ///   - span: A `Span` previously returned by `Observe.startSpan()`.
    ///   - body: The async work to execute within this span's context.
    /// - Returns: The value returned by `body`.
    @discardableResult
    static func withSpan<T: Sendable>(
        _ span: Span,
        _ body: @Sendable () async throws -> T
    ) async rethrows -> T {
        try await withSpanInternal(span, body)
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
