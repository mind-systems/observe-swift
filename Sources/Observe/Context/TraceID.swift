/// Formats a `UInt64` as exactly 16 lowercase hex chars, zero-padded.
///
/// The literal `0123456789abcdef` alphabet guarantees lowercase and avoids
/// `String(value, radix: 16)`, which drops leading zeros and would produce
/// ids shorter than the required 16/32 chars.
func hex16(_ value: UInt64) -> String {
    let alphabet: [UInt8] = Array("0123456789abcdef".utf8)
    var bytes = [UInt8](repeating: 0, count: 16)
    var v = value
    for i in stride(from: 15, through: 0, by: -1) {
        bytes[i] = alphabet[Int(v & 0xf)]
        v >>= 4
    }
    return String(decoding: bytes, as: UTF8.self)
}

/// Generates a fresh W3C-compliant trace id: 16 random bytes → 32 lowercase hex chars.
///
/// Retries while both 64-bit halves are zero (all-zero is invalid per the W3C spec).
func newTraceId() -> String {
    var rng = SystemRandomNumberGenerator()
    while true {
        let hi: UInt64 = rng.next()
        let lo: UInt64 = rng.next()
        guard hi != 0 || lo != 0 else { continue }
        return hex16(hi) + hex16(lo)
    }
}

/// Generates a fresh W3C-compliant span id: 8 random bytes → 16 lowercase hex chars.
///
/// Retries while the value is zero (all-zero is invalid per the W3C spec).
func newSpanId() -> String {
    var rng = SystemRandomNumberGenerator()
    while true {
        let word: UInt64 = rng.next()
        guard word != 0 else { continue }
        return hex16(word)
    }
}
