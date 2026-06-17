/// The severity level of a log record.
public enum Level: String, CaseIterable {
    case trace
    case debug
    case info
    case warn
    case error
    case fatal

    static let severity: [Level: (number: Int, text: String)] = [
        .trace: (1, "TRACE"),
        .debug: (5, "DEBUG"),
        .info: (9, "INFO"),
        .warn: (13, "WARN"),
        .error: (17, "ERROR"),
        .fatal: (21, "FATAL"),
    ]

    var severityNumber: Int { Level.severity[self]!.number }
    var severityText: String { Level.severity[self]!.text }
}
