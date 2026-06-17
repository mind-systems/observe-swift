struct InstrumentationScope: Codable, Equatable {
    let name: String
    let version: String

    static let `default` = InstrumentationScope(name: "observe", version: "0.1.0")
}

struct ScopeLogs: Codable, Equatable {
    let scope: InstrumentationScope
    let logRecords: [LogRecord]
}

struct ResourceLogs: Codable, Equatable {
    let resource: Resource
    let scopeLogs: [ScopeLogs]
}

struct ExportLogsServiceRequest: Codable, Equatable {
    let resourceLogs: [ResourceLogs]
}
