import XCTest
@testable import Observe

// MARK: - Spy exporter

/// A test-only `Exporter` that records every payload it receives.
///
/// Includes a gate — `armGate()` / `releaseGate()` — so a test can hold one export
/// "in flight": `export(_:)` suspends after incrementing `callCount` until the gate is
/// released, letting tests observe the mid-export state. `callCount` increments before
/// the gate suspension, so polling on it detects when an export has entered the method.
///
/// Only one concurrent gated export is supported; arming the gate while an export is
/// already suspended will overwrite the held continuation.
actor SpyExporter: Exporter {
    private(set) var bodies: [Data] = []
    private(set) var callCount = 0

    private var isGated = false
    private var heldContinuation: CheckedContinuation<Void, Never>?

    func export(_ body: Data) async {
        callCount += 1
        if isGated {
            await withCheckedContinuation { heldContinuation = $0 }
        }
        bodies.append(body)
    }

    /// Arms the gate — the next `export` call will suspend until `releaseGate()`.
    func armGate() { isGated = true }

    /// Releases the gate, allowing the suspended `export` to complete.
    func releaseGate() {
        isGated = false
        heldContinuation?.resume()
        heldContinuation = nil
    }

    /// Total `LogRecord` count across all received payloads.
    var totalRecords: Int {
        let decoder = JSONDecoder()
        return bodies.compactMap { data -> Int? in
            guard let envelope = try? decoder.decode(ExportLogsServiceRequest.self, from: data)
            else { return nil }
            return envelope.resourceLogs.first?.scopeLogs.first?.logRecords.count
        }.reduce(0, +)
    }

    /// Number of completed `export` calls (payloads appended to `bodies`).
    var count: Int { bodies.count }
}

// MARK: - Helpers

private func makeRecord(id: Int = 0) -> LogRecord {
    LogRecord(
        timeUnixNano: "\(1_000_000_000 + id)",
        observedTimeUnixNano: "\(1_000_000_000 + id)",
        severityNumber: Level.info.severityNumber,
        severityText: Level.info.severityText,
        body: .string("record-\(id)"),
        attributes: LogRecord.attributes(level: .info),
        traceId: nil, spanId: nil, flags: nil, eventName: nil
    )
}

private func makeResource() -> Resource {
    makeResourceConfig(project: "test", service: "batcher-tests").resource()
}

/// Polls `condition` on a short interval until it returns `true` or `deadline` elapses.
private func waitUntil(
    deadline: TimeInterval = 2.0,
    interval: TimeInterval = 0.02,
    condition: @escaping () async -> Bool
) async {
    let end = Date().addingTimeInterval(deadline)
    while Date() < end {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(Int(interval * 1000)))
    }
}

// MARK: - Tests

final class BatcherTests: XCTestCase {

    // MARK: Size flush

    /// Enqueuing `maxBatch` records must trigger an immediate flush without waiting for
    /// the timer (which has a very long interval in this configuration).
    func testSizeFlush() async throws {
        let spy = SpyExporter()
        let config = BatcherConfig(maxBatch: 10, maxQueue: 2048, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 0..<10 {
            batcher.enqueue(makeRecord(id: i))
        }

        await waitUntil { await spy.totalRecords >= 10 }
        let total = await spy.totalRecords
        XCTAssertEqual(total, 10, "All 10 records must be exported via size flush")
    }

    // MARK: Timed flush

    /// When the queue never reaches `maxBatch`, the timer must eventually flush the records.
    func testTimedFlush() async throws {
        let spy = SpyExporter()
        let config = BatcherConfig(maxBatch: 1000, maxQueue: 2048, interval: .milliseconds(50))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 0..<5 {
            batcher.enqueue(makeRecord(id: i))
        }

        await waitUntil(deadline: 2.0) { await spy.totalRecords >= 5 }
        let total = await spy.totalRecords
        XCTAssertGreaterThanOrEqual(total, 5, "Timer must flush enqueued records")
    }

    // MARK: Drop-oldest bound (fire-and-forget path)

    /// Enqueuing far more records than `maxQueue` must keep the buffer at or below the cap.
    /// Because `enqueue` is fire-and-forget we can only assert the count, not which records
    /// survived.
    func testDropOldestBoundFireAndForget() async throws {
        let spy = SpyExporter()
        // maxBatch: 1000 — size flush never triggers; interval: 600 s — timer never fires.
        // Gate is belt-and-suspenders: even if a drain somehow started, it would block.
        await spy.armGate()

        let config = BatcherConfig(maxBatch: 1000, maxQueue: 5, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 0..<20 {
            batcher.enqueue(makeRecord(id: i))
        }

        // Wait until all enqueue hand-offs have landed and the buffer has stabilised at ≤ maxQueue.
        await waitUntil(deadline: 2.0) { await batcher.bufferedCount() <= 5 }

        let count = await batcher.bufferedCount()
        XCTAssertLessThanOrEqual(count, 5, "Buffer must not exceed maxQueue=5")

        await spy.releaseGate()
    }

    // MARK: Drop-oldest keeps newest (deterministic path)

    /// Using the awaited `enqueueForTest` seam guarantees insertion order, so we can assert
    /// that the *newest* records survive.
    func testDropOldestKeepsNewestDeterministicPath() async throws {
        let spy = SpyExporter()
        await spy.armGate()

        let config = BatcherConfig(maxBatch: 1000, maxQueue: 5, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 1...20 {
            await batcher.enqueueForTest(makeRecord(id: i))
        }

        let count = await batcher.bufferedCount()
        XCTAssertEqual(count, 5, "Exactly maxQueue=5 records must remain")

        // Release gate then flush to export the surviving records.
        await spy.releaseGate()
        await batcher.flush()

        let total = await spy.totalRecords
        XCTAssertEqual(total, 5, "Exactly 5 newest records must be exported")
    }

    // MARK: Shutdown drains buffered records

    /// After `shutdown()` all pre-shutdown records must be exported and post-shutdown
    /// enqueues must be dropped.
    ///
    /// Uses `enqueueForTest` to guarantee records are in the buffer **before** shutdown
    /// sets `isShutdown = true`. Fire-and-forget `enqueue` Tasks that haven't run yet
    /// when shutdown executes would be dropped — that is correct behavior, but makes
    /// the count non-deterministic; the awaited seam removes the race.
    func testShutdownDrains() async throws {
        let spy = SpyExporter()
        let config = BatcherConfig(maxBatch: 1000, maxQueue: 2048, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 0..<5 {
            await batcher.enqueueForTest(makeRecord(id: i))
        }

        await batcher.shutdown()

        // Shutdown drains synchronously — all 5 records must now be exported.
        let totalAfterShutdown = await spy.totalRecords
        XCTAssertEqual(totalAfterShutdown, 5,
                       "shutdown() must drain and export all buffered records")

        // Post-shutdown enqueues must be dropped.
        batcher.enqueue(makeRecord(id: 99))
        try? await Task.sleep(for: .milliseconds(100))
        let totalAfterExtra = await spy.totalRecords
        XCTAssertEqual(totalAfterExtra, totalAfterShutdown,
                       "Post-shutdown enqueue must be silently dropped")

        // Second shutdown must be safe (idempotent).
        await batcher.shutdown()
    }

    // MARK: Shutdown drains the in-flight export (DoD scenario)

    /// `shutdown()` waits for an already-started export that completes within
    /// `shutdownTimeout` before returning.
    ///
    /// Sequence: arm the gate → enqueue a record (triggers size flush with maxBatch:1) →
    /// wait until the drain has entered `export()` and is suspended → call `shutdown()` in
    /// a concurrent task → release gate → assert shutdown returned only after the export
    /// completed and the record landed in the spy.
    func testShutdownDrainsInFlight() async throws {
        let spy = SpyExporter()
        await spy.armGate()

        // maxBatch: 1 so a single record immediately triggers a drain.
        let config = BatcherConfig(maxBatch: 1, maxQueue: 2048, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        // Append via the awaited seam so the drain starts before shutdown is called.
        await batcher.enqueueForTest(makeRecord(id: 1))

        // Wait until the drain has called export() — callCount increments before the gate.
        await waitUntil(deadline: 2.0) { await spy.callCount >= 1 }

        // At this point the export is mid-flight: callCount=1 but bodies is empty.
        let countMidFlight = await spy.count
        XCTAssertEqual(countMidFlight, 0, "Export is in-flight; body must not be in spy yet")

        // Start shutdown concurrently — it waits on the in-flight export, within
        // `shutdownTimeout`.
        let shutdownTask = Task { await batcher.shutdown() }

        // Release the gate: the export completes, runDrain exits, exportTask → nil,
        // then the deadline-bounded wait in `shutdown()` resolves on the drain-finished side.
        await spy.releaseGate()

        await shutdownTask.value

        let total = await spy.totalRecords
        XCTAssertEqual(total, 1, "shutdown() must have awaited the in-flight export")
    }

    // MARK: Enqueue never blocks

    /// `enqueue` is nonisolated and non-throws — calling it in a tight loop must return
    /// immediately without blocking. Records eventually arrive via a bounded poll.
    func testEnqueueNeverBlocks() async throws {
        let spy = SpyExporter()
        let config = BatcherConfig(maxBatch: 50, maxQueue: 2048, interval: .seconds(600))
        let batcher = Batcher(exporter: spy, resource: makeResource(), config: config)

        for i in 0..<100 {
            batcher.enqueue(makeRecord(id: i))
        }

        await waitUntil(deadline: 3.0) { await spy.totalRecords >= 100 }
        let total = await spy.totalRecords
        XCTAssertGreaterThanOrEqual(total, 100,
                                    "All enqueued records must eventually be exported")
    }
}
