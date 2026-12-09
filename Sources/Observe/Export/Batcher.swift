import Foundation

/// Actor-isolated bounded buffer that batches `LogRecord`s and exports them via an
/// injected `Exporter`.
///
/// ## Reentrancy invariant
///
/// When `runDrain()` suspends at `await exporter.export(body)` the actor is free to
/// process other calls (enqueue, flush, timer). Safety is maintained by **removing the
/// batch from the buffer before the await**: each drained batch is popped into a local
/// `let`, so a reentrant call sees the already-shrunken buffer and can never re-send
/// the same records.
///
/// A single `exportTask` serializes drain loops: `scheduleDrain()` only starts a new
/// task when `exportTask == nil`; the loop exits when the buffer is empty **or** its task
/// is cancelled, and nils `exportTask` in the same synchronous (await-free) region on
/// either path. This eliminates the lost-wakeup window — a record enqueued before that
/// region keeps the loop going, one enqueued after starts a fresh task. A cancelled exit
/// happens only during `shutdown()`, after which `append` accepts no records.
///
/// ## Timer lifetime
///
/// `runTimer()` is launched with `[weak self]` **only** to guard entry: once the actor
/// is alive the loop holds `self` strongly for its lifetime. This is intentional — the
/// `Batcher` is a process-lifetime singleton, and the timer keeps it alive until
/// `shutdown()` cancels it. Do not "fix" this by removing the `[weak self]`.
actor Batcher {
    private let exporter: any Exporter
    private let resource: Resource
    private let config: BatcherConfig

    private var buffer: [LogRecord] = []
    private var exportTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var isShutdown = false

    private let encoder = JSONEncoder()

    init(exporter: any Exporter, resource: Resource, config: BatcherConfig = BatcherConfig()) {
        self.exporter = exporter
        self.resource = resource
        self.config = config
        Task { await self.startTimer() }
    }

    private func startTimer() {
        // Guard closes the init/shutdown race: if shutdown() ran before this deferred
        // Task executed, skip installing a timer that would never be cancelled.
        guard !isShutdown else { return }
        timerTask = Task { [weak self] in await self?.runTimer() }
    }

    // MARK: - Public API

    /// Enqueues `record` for export. Returns immediately — never blocks, never throws.
    ///
    /// The hand-off is fire-and-forget: the record is appended in an independent `Task`,
    /// so cross-call ordering is **not** guaranteed. Tests must not assert ordering on
    /// this path; use `enqueueForTest(_:)` when deterministic insertion order is required.
    nonisolated func enqueue(_ record: LogRecord) {
        Task { await self.append(record) }
    }

    /// Drains all records currently in the buffer and awaits their export.
    ///
    /// - Note: This is **not** a barrier against `enqueue` hand-off Tasks that have not
    ///   yet executed. Records passed to `enqueue` in a synchronous burst immediately
    ///   before calling `flush()` may not yet have been appended when the drain runs —
    ///   those records are neither drained nor awaited. For a guaranteed flush of a known
    ///   set of records, use `enqueueForTest(_:)` (test-only) or wait for the timed
    ///   flush.
    func flush() async {
        scheduleDrain()
        await exportTask?.value
    }

    /// Stops accepting new records, cancels the timer, and drains the buffer. Returns when
    /// the drain completes or when `config.shutdownTimeout` elapses, whichever comes
    /// first. At the deadline it cancels the in-flight export and discards the remaining
    /// records. Safe to call more than once.
    func shutdown() async {
        isShutdown = true
        timerTask?.cancel()
        timerTask = nil
        scheduleDrain()
        guard let task = exportTask else { return }

        // Race "drain finished" against "deadline" without awaiting the export task
        // inside a structured group: a host exporter may ignore cancellation, and the
        // wait must still end at the deadline.
        let timeout = config.shutdownTimeout
        let race = ShutdownRace()
        let finished: Bool = await withCheckedContinuation { continuation in
            race.install(continuation)
            Task {
                await task.value
                race.finish(true)
            }
            let sleeper = Task {
                try? await Task.sleep(for: timeout)
                race.finish(false)
            }
            race.setSleeper(sleeper)
        }
        race.cancelSleeper()

        if !finished {
            task.cancel()
            buffer.removeAll()
        }
    }

    // MARK: - Internal test seams

    /// Appends `record` directly and awaits the append before returning. Use this in
    /// tests when you need a guaranteed insertion order; production code uses `enqueue`.
    func enqueueForTest(_ record: LogRecord) async {
        append(record)
    }

    /// Returns the current number of records in the buffer. Actor-isolated — call sites
    /// must `await` it.
    func bufferedCount() -> Int {
        buffer.count
    }

    // MARK: - Private

    private func append(_ record: LogRecord) {
        guard !isShutdown else { return }
        buffer.append(record)
        if buffer.count > config.maxQueue {
            buffer.removeFirst(buffer.count - config.maxQueue)
        }
        if buffer.count >= config.maxBatch {
            scheduleDrain()
        }
    }

    private func scheduleDrain() {
        guard exportTask == nil else { return }
        exportTask = Task { [weak self] in await self?.runDrain() }
    }

    private func runDrain() async {
        while !buffer.isEmpty && !Task.isCancelled {
            let batch = Array(buffer.prefix(config.maxBatch))
            buffer.removeFirst(batch.count)
            if let body = encode(batch) {
                await exporter.export(body)
            }
        }
        exportTask = nil
    }

    private func encode(_ records: [LogRecord]) -> Data? {
        let envelope = ExportLogsServiceRequest(
            resourceLogs: [
                ResourceLogs(
                    resource: resource,
                    scopeLogs: [
                        ScopeLogs(scope: .default, logRecords: records)
                    ]
                )
            ]
        )
        return try? encoder.encode(envelope)
    }

    private func runTimer() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: config.interval)
            if Task.isCancelled { break }
            scheduleDrain()
        }
    }
}

/// One-shot rendezvous between a finished drain and the shutdown deadline: the first
/// `finish` wins and resumes the installed continuation exactly once; later calls are
/// ignored. A `finish` that arrives before the continuation is installed is stored and
/// delivered at install time.
///
/// `@unchecked Sendable` is safe: all mutable state is guarded by `lock`, and the
/// continuation is resumed outside the locked region.
private final class ShutdownRace: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?
    private var sleeper: Task<Void, Never>?

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        let ready: Bool? = lock.withLock {
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        if let ready { continuation.resume(returning: ready) }
    }

    func finish(_ value: Bool) {
        let toResume: CheckedContinuation<Bool, Never>? = lock.withLock {
            guard result == nil else { return nil }
            result = value
            let pending = continuation
            continuation = nil
            return pending
        }
        toResume?.resume(returning: value)
    }

    /// Stores the deadline timer so it can be cancelled once the race is decided; if the
    /// race is already decided the timer is cancelled at once.
    func setSleeper(_ task: Task<Void, Never>) {
        let decided: Bool = lock.withLock {
            sleeper = task
            return result != nil
        }
        if decided { task.cancel() }
    }

    func cancelSleeper() {
        let task = lock.withLock { sleeper }
        task?.cancel()
    }
}
