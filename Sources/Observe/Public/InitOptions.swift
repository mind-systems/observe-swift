import Foundation

/// Configuration for initializing the Observe SDK.
///
/// Pass an `InitOptions` value to `Observe.start(_:)` to configure the
/// resource attributes and transport for this process.
public struct InitOptions: Sendable {
    /// The project identifier shared across services (e.g. `"tradeoxy"`, `"mind"`).
    public var project: String
    /// The service name for this process (e.g. `"broker"`, `"api"`).
    public var service: String
    /// The OTLP/HTTP endpoint to deliver log records to.
    public var endpoint: URL
    /// Custom exporter — if `nil`, a `URLSessionExporter` for `endpoint` is used.
    public var exporter: Exporter?
    /// Batcher tuning — if `nil`, `BatcherConfig()` defaults are used.
    public var batch: BatcherConfig?
    /// Custom HTTP headers applied by the built-in `URLSessionExporter`, e.g. `Authorization`.
    /// Ignored when a custom `exporter` is supplied — host-injected exporters handle their own auth.
    public var headers: [String: String]
    /// Called on non-fatal SDK errors (e.g. duplicate init, reserved attribute key).
    public var onError: (@Sendable (Error) -> Void)?

    public init(
        project: String,
        service: String,
        endpoint: URL,
        exporter: Exporter? = nil,
        batch: BatcherConfig? = nil,
        headers: [String: String] = [:],
        onError: (@Sendable (Error) -> Void)? = nil
    ) {
        self.project = project
        self.service = service
        self.endpoint = endpoint
        self.exporter = exporter
        self.batch = batch
        self.headers = headers
        self.onError = onError
    }
}
