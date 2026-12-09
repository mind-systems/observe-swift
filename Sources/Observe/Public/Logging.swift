import Foundation

public extension Observe {
    /// Emits a log record at the given severity level.
    ///
    /// The active trace context (if any) is stamped automatically — no call-site changes
    /// are needed. When called before `start`, the record is silently dropped. This
    /// function never throws and returns promptly.
    ///
    /// - Parameters:
    ///   - level: Severity of the record.
    ///   - message: Human-readable message body.
    ///   - attrs: Optional structured attributes. The key `"level"` is reserved; if
    ///     present its value is dropped and `onError` is notified with
    ///     `ObserveError.reservedAttributeOverridden`.
    static func log(_ level: Level, _ message: String, attrs: [String: Any]? = nil) {
        guard let rt = ObserveState.shared.current else { return }
        // Convert attrs, dropping the reserved 'level' key.
        var extras: [KeyValue] = []
        if let attrs {
            for (key, val) in attrs {
                if key == "level" {
                    rt.onError?(ObserveError.reservedAttributeOverridden("level"))
                    continue
                }
                extras.append(KeyValue(key: key, value: anyValue(val)))
            }
        }
        let ctx = getActiveContext()
        let now = nowUnixNanoString()
        let record = LogRecord(
            timeUnixNano: now,
            observedTimeUnixNano: now,
            severityNumber: level.severityNumber,
            severityText: level.severityText,
            body: .string(message),
            attributes: LogRecord.attributes(level: level, extra: extras),
            traceId: ctx?.traceId,
            spanId: ctx?.spanId,
            flags: ctx?.traceFlags,
            eventName: nil
        )
        rt.batcher.enqueue(record)
    }

    /// Drains all currently buffered records to the exporter and awaits completion.
    ///
    /// Pre-init this is a safe no-op. Not a barrier against `log` calls whose internal
    /// hand-off has not yet executed — use polling in tests.
    static func flush() async {
        await ObserveState.shared.current?.batcher.flush()
    }

    /// Drains buffered records to the exporter within `BatcherConfig.shutdownTimeout`
    /// (set through `InitOptions.batch`) and returns as soon as the drain completes.
    /// If the deadline passes first, it cancels the in-flight export and abandons the
    /// remaining records, so an unreachable backend never holds up the host's shutdown.
    /// It then resets the SDK to its pre-init state.
    ///
    /// Safe to call multiple times. After `shutdown`, `Observe.start` may be called
    /// again to re-initialize (useful in test teardowns).
    static func shutdown() async {
        await ObserveState.shared.current?.batcher.shutdown()
        ObserveState.shared.clear()
    }
}

// MARK: - Internal helpers

/// Builds the `service.start` restart marker record (decision #3 in plan 09).
///
/// The record is deliberately unstamped (no `traceId`/`spanId`/`flags`) so it
/// matches the contract fixture shape. Severities are single-sourced from
/// `Level.info` rather than literal values.
func makeServiceStartRecord() -> LogRecord {
    let now = nowUnixNanoString()
    return LogRecord(
        timeUnixNano: now,
        observedTimeUnixNano: now,
        severityNumber: Level.info.severityNumber,
        severityText: Level.info.severityText,
        body: .string("service.start"),
        attributes: LogRecord.attributes(
            level: .info,
            extra: [KeyValue("event.name", string: "service.start")]
        ),
        traceId: nil,
        spanId: nil,
        flags: nil,
        eventName: "service.start"
    )
}

/// Returns the current wall-clock time as a decimal nanosecond string.
///
/// Uses `Foundation.Date` (already in the dependency graph). Effective precision is
/// ~µs at the current epoch (Double mantissa), which is sufficient for log ordering.
func nowUnixNanoString() -> String {
    String(UInt64((Date().timeIntervalSince1970 * 1_000_000_000).rounded()))
}

/// Converts a loosely-typed `Any` value to the SDK's `AnyValue` discriminated union.
///
/// Type-switch order: `Bool` first to avoid `NSNumber` coercion where a `Bool` would
/// otherwise match `Int`; then integers, `Double`, `String`; catch-all uses
/// `String(describing:)`.
func anyValue(_ v: Any) -> AnyValue {
    if let b = v as? Bool {
        return .bool(b)
    } else if let i = v as? Int {
        return .int(Int64(i))
    } else if let i = v as? Int64 {
        return .int(i)
    } else if let d = v as? Double {
        return .double(d)
    } else if let s = v as? String {
        return .string(s)
    } else {
        return .string(String(describing: v))
    }
}
