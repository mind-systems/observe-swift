struct LogRecord: Codable, Equatable {
    // Contract: time fields are decimal strings, not JSON numbers.
    let timeUnixNano: String
    let observedTimeUnixNano: String
    let severityNumber: Int
    let severityText: String
    let body: AnyValue
    let attributes: [KeyValue]
    // Optional fields — omitted entirely when nil (synthesized encodeIfPresent).
    let traceId: String?
    let spanId: String?
    let flags: Int?
    let eventName: String?

    /// Builds the `attributes` array with the canonical `level` attribute first,
    /// followed by any caller-supplied extras.
    static func attributes(level: Level, extra: [KeyValue] = []) -> [KeyValue] {
        var attrs: [KeyValue] = [KeyValue("level", string: level.rawValue)]
        attrs.append(contentsOf: extra)
        return attrs
    }
}
