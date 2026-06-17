import XCTest
@testable import Observe

final class AmbientContextTests: XCTestCase {

    // Fixed sample context used across all tests.
    private let ctx = TraceContext(
        traceId: "0af7651916cd43dd8448eb211c80319c",
        spanId: "b7ad6b7169203331",
        traceFlags: 1
    )

    private let ctx2 = TraceContext(
        traceId: "1234567890abcdef1234567890abcdef",
        spanId: "fedcba9876543210",
        traceFlags: 0
    )

    // MARK: - No context → nil

    /// Outside any scope `getActiveContext()` must return `nil`.
    func testNoContextIsNil() {
        XCTAssertNil(getActiveContext(), "No active context expected at startup")
    }

    // MARK: - Visible synchronously

    /// Inside a sync `runWithContext` scope the context must equal the bound value.
    func testVisibleSynchronously() {
        runWithContext(ctx) {
            XCTAssertEqual(getActiveContext(), ctx, "Context must be visible synchronously")
        }
    }

    // MARK: - Restored after scope (sync)

    /// After the sync scope exits, `getActiveContext()` must return `nil`.
    func testRestoredAfterSyncScope() {
        runWithContext(ctx) { _ = getActiveContext() }
        XCTAssertNil(getActiveContext(), "Context must be nil after sync scope exits")
    }

    // MARK: - Sync overload return value

    /// The sync overload must forward the closure's return value to the caller.
    func testSyncOverloadReturnValue() {
        let result = runWithContext(ctx) { getActiveContext() }
        XCTAssertEqual(result, ctx)
    }

    // MARK: - Visible across await

    /// After a suspension point inside the async scope the context must still be present,
    /// proving real across-`await` propagation via `@TaskLocal`.
    func testVisibleAcrossAwait() async {
        await runWithContext(ctx) {
            await Task.yield()
            XCTAssertEqual(
                getActiveContext(), ctx,
                "Context must survive across an await boundary"
            )
        }
    }

    // MARK: - Restored after scope (async)

    /// After the async scope exits, `getActiveContext()` must return `nil`.
    func testRestoredAfterAsyncScope() async {
        await runWithContext(ctx) { await Task.yield() }
        XCTAssertNil(getActiveContext(), "Context must be nil after async scope exits")
    }

    // MARK: - Child task inherits via async let

    /// A child task spawned with `async let` must inherit the active context.
    func testChildTaskInheritsViaAsyncLet() async {
        await runWithContext(ctx) {
            async let childContext = getActiveContext()
            let result = await childContext
            XCTAssertEqual(result, ctx, "async-let child must inherit the active context")
        }
    }

    // MARK: - Child task inherits via TaskGroup

    /// A task-group child must inherit the active context.
    func testChildTaskInheritsViaTaskGroup() async {
        await runWithContext(ctx) {
            await withTaskGroup(of: TraceContext?.self) { group in
                group.addTask { getActiveContext() }
                for await result in group {
                    XCTAssertEqual(result, ctx, "TaskGroup child must inherit the active context")
                }
            }
        }
    }

    // MARK: - Task.detached does NOT inherit (the carve-out)

    /// A `Task.detached` inside the scope must see `nil` — it starts with a clean
    /// task-local slate and does not inherit values from its spawning context.
    /// This is the headline correctness test for the `@TaskLocal` carve-out.
    func testDetachedTaskDoesNotInherit() async {
        await runWithContext(ctx) {
            let detachedContext = await Task.detached { getActiveContext() }.value
            XCTAssertNil(
                detachedContext,
                "Task.detached must NOT inherit the active context — this is the expected carve-out"
            )
        }
    }

    // MARK: - Nested scopes restore the parent

    /// After an inner scope exits the outer context must be visible again, and after
    /// both scopes exit, `nil` must be returned.
    func testNestedScopesRestoreParent() {
        runWithContext(ctx) {
            XCTAssertEqual(getActiveContext(), ctx)

            runWithContext(ctx2) {
                XCTAssertEqual(
                    getActiveContext(), ctx2,
                    "Inner scope must shadow the outer context"
                )
            }

            XCTAssertEqual(
                getActiveContext(), ctx,
                "After inner scope exits, outer context must be restored"
            )
        }

        XCTAssertNil(
            getActiveContext(),
            "After all scopes exit, context must be nil"
        )
    }
}
