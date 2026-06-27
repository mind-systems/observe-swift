import Foundation

// Internal runtime state — holds the batcher and optional error callback.
struct Runtime {
    let batcher: Batcher
    let onError: (@Sendable (Error) -> Void)?
}

/// Thread-safe global holder for the active SDK runtime.
///
/// `@unchecked Sendable` is safe: all mutation is serialized by `lock`;
/// the stored `Runtime` contains a `Sendable` actor (`Batcher`).
final class ObserveState: @unchecked Sendable {
    static let shared = ObserveState()
    private let lock = NSLock()
    private var runtime: Runtime?

    private init() {}

    /// Installs a new `Runtime` under the lock, constructing it lazily only when
    /// no runtime is present. A losing concurrent or sequential second call returns
    /// the existing runtime **without calling `make`**, preventing orphan `Batcher`
    /// instances (each `Batcher.init` spawns a process-lifetime timer `Task`).
    ///
    /// - Returns: The runtime (new or existing) and whether this call was the installer.
    func install(_ make: () -> Runtime) -> (runtime: Runtime, didInstall: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let existing = runtime {
            return (existing, false)
        }
        let new = make()
        runtime = new
        return (new, true)
    }

    var current: Runtime? { lock.withLock { runtime } }

    func clear() { lock.withLock { runtime = nil } }
}

public extension Observe {
    /// Initializes the SDK for this process.
    ///
    /// Builds the resource attributes, exporter, and batcher from `options`, then
    /// emits the `service.start` restart marker. Calling `start` a second time is a
    /// no-op; `options.onError` is invoked with `ObserveError.alreadyInitialized`.
    static func start(_ options: InitOptions) {
        let (rt, didInstall) = ObserveState.shared.install {
            let resource = makeResourceConfig(
                project: options.project,
                service: options.service
            ).resource()
            let exporter = options.exporter
                ?? URLSessionExporter(endpoint: options.endpoint, headers: options.headers)
            let batcher = Batcher(
                exporter: exporter,
                resource: resource,
                config: options.batch ?? BatcherConfig()
            )
            return Runtime(batcher: batcher, onError: options.onError)
        }
        guard didInstall else {
            options.onError?(ObserveError.alreadyInitialized)
            return
        }
        rt.batcher.enqueue(makeServiceStartRecord())
    }
}
