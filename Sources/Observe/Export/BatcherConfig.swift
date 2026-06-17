/// Tuning knobs for the in-memory batching buffer that sits between `log` and the
/// OTLP exporter. All values have safe defaults; override only when the consuming
/// service has specific throughput or memory requirements.
public struct BatcherConfig: Sendable {
    /// Number of records that trigger an immediate flush (size-based flush threshold).
    public var maxBatch: Int

    /// Hard cap on in-memory records; oldest records are dropped when the queue is full.
    public var maxQueue: Int

    /// How often the timer fires a flush regardless of queue size (timed-flush interval).
    public var interval: Duration

    public init(
        maxBatch: Int = 100,
        maxQueue: Int = 2048,
        interval: Duration = .seconds(5)
    ) {
        self.maxBatch = maxBatch
        self.maxQueue = maxQueue
        self.interval = interval
    }
}
