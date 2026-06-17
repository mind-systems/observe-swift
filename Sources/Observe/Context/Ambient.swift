/// Namespace for the ambient trace-context `@TaskLocal` slot.
///
/// Task-local values are inherited by child tasks (`async let`, `TaskGroup`) and
/// flow across `await` in the same structured task tree. **`Task.detached` does NOT
/// inherit them** — a detached task starts with a clean slate and sees `nil`. A host
/// that needs context across a detached boundary must extract and re-bind explicitly.
enum Ambient {
    /// The active trace context for the current task, or `nil` when no scope is active.
    @TaskLocal static var current: TraceContext?
}

/// Returns the active `TraceContext` for the current task, or `nil` when called
/// outside any `runWithContext` scope (e.g. at startup, in schedulers).
func getActiveContext() -> TraceContext? {
    Ambient.current
}

/// Binds `ctx` as the active trace context for the dynamic scope of `body` (async).
///
/// The context is visible across `await` and is inherited by child tasks spawned
/// with `async let` or `TaskGroup` for the duration of `body`. When `body` returns
/// (or throws), the prior value is restored automatically.
///
/// - Note: **`Task.detached` inside `body` does NOT inherit the context** — it sees
///   `nil`. Use `inject`/`extract` to propagate context across detached-task boundaries.
@discardableResult
func runWithContext<T: Sendable>(
    _ ctx: TraceContext,
    _ body: @Sendable () async throws -> T
) async rethrows -> T {
    try await Ambient.$current.withValue(ctx, operation: body)
}

/// Binds `ctx` as the active trace context for the dynamic scope of `body` (sync).
///
/// Identical semantics to the async overload, but accepts a synchronous closure.
/// The prior value is restored when `body` returns or throws.
///
/// - Note: **`Task.detached` inside `body` does NOT inherit the context** — it sees
///   `nil`. Use `inject`/`extract` to propagate context across detached-task boundaries.
@discardableResult
func runWithContext<T>(
    _ ctx: TraceContext,
    _ body: () throws -> T
) rethrows -> T {
    try Ambient.$current.withValue(ctx, operation: body)
}
