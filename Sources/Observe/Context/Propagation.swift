/// Writes the W3C `traceparent` header for the active trace context into `carrier`.
///
/// The header value is `"00-<traceId>-<spanId>-<2-hex flags>"`, where the flags byte
/// is the low byte of `traceFlags` formatted as two zero-padded lowercase hex digits
/// (e.g. `1 → "01"`, `255 → "ff"`). The `hex16` helper from `TraceID.swift` is reused
/// via `.suffix(2)` — no additional formatter, no Foundation.
///
/// If no trace context is active (`getActiveContext()` returns `nil`), this function
/// is a silent no-op — it never throws, crashes, or writes anything.
func injectInternal(_ carrier: inout some Carrier) {
    guard let ctx = getActiveContext() else { return }
    let flagsHex = String(hex16(UInt64(ctx.traceFlags & 0xff)).suffix(2))
    let value = "00-\(ctx.traceId)-\(ctx.spanId)-\(flagsHex)"
    carrier.set("traceparent", value)
}

/// Parses a W3C `traceparent` header from `carrier` and returns a `TraceContext`,
/// or `nil` if the header is absent or malformed.
///
/// Validation rules — any single failure returns `nil`; the function never throws:
/// - Exactly 4 `-`-separated fields (empty fields are preserved by using
///   `omittingEmptySubsequences: false`, so `"00--<spanId>-01"` is caught).
/// - Version must be `"00"`.
/// - `traceId`: exactly 32 lowercase-hex chars, not all-zero.
/// - `spanId`: exactly 16 lowercase-hex chars, not all-zero.
/// - `flags`: exactly 2 lowercase-hex chars.
/// Uppercase hex is rejected (W3C defines lowercase; `Int(_:radix:16)` alone also
/// accepts uppercase and leading sign chars — alphabet validation runs first).
///
/// On success the host typically binds the returned context ambiently via
/// `runWithContext(extracted) { ... }`.
func extractInternal(_ carrier: some Carrier) -> TraceContext? {
    guard let header = carrier.get("traceparent") else { return nil }
    // omittingEmptySubsequences: false is mandatory — default `split` omits empty
    // subsequences, causing "00--<spanId>-01" to collapse to 3 parts and slip
    // through a naïve arity check.
    let parts = header.split(separator: "-", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    let version = parts[0]
    let traceId = parts[1]
    let spanId  = parts[2]
    let flags   = parts[3]
    guard version == "00" else { return nil }
    guard isLowerHex(traceId, count: 32),
          !traceId.allSatisfy({ $0 == "0" }) else { return nil }
    guard isLowerHex(spanId, count: 16),
          !spanId.allSatisfy({ $0 == "0" }) else { return nil }
    guard isLowerHex(flags, count: 2) else { return nil }
    // Safe to force-unwrap after the lowercase-hex check above.
    guard let flagsInt = Int(flags, radix: 16) else { return nil }
    return TraceContext(
        traceId: String(traceId),
        spanId: String(spanId),
        traceFlags: flagsInt
    )
}

/// Returns `true` if `s` is exactly `count` lowercase-hex characters.
///
/// Uses explicit alphabet membership (`"0123456789abcdef"`) rather than
/// `Int(_:radix:16)` alone, which would accept uppercase letters and leading `+`/`-`.
private func isLowerHex(_ s: Substring, count: Int) -> Bool {
    s.count == count && s.allSatisfy { "0123456789abcdef".contains($0) }
}
