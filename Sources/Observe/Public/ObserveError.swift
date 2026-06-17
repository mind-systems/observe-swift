/// Non-fatal errors the SDK may surface via `InitOptions.onError`.
public enum ObserveError: Error {
    /// `Observe.start` was called more than once. The second call is a no-op.
    case alreadyInitialized
    /// A caller-supplied key in `attrs` shadows the SDK-managed `level` attribute.
    /// The SDK's value wins; the caller-supplied value is dropped.
    case reservedAttributeOverridden(String)
}
