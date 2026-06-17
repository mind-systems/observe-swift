/// The ambient trace context carried on `@TaskLocal` storage.
///
/// `traceId` and `spanId` are lowercase hex strings (minted in span-lifecycle code,
/// parsed from `traceparent` during extraction). `traceFlags` is the W3C trace-flags
/// byte represented as an `Int` (bit 0 = sampled).
///
/// Declared `Sendable` explicitly — required for use as a `@TaskLocal` value.
public struct TraceContext: Sendable, Equatable {
    public let traceId: String
    public let spanId: String
    public let traceFlags: Int
}
