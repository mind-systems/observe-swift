/// Abstract carrier for W3C `traceparent` propagation.
///
/// A carrier is any map-like type that can get and set string values by key.
/// Value-type carriers (e.g. `DictionaryCarrier`) use `mutating set`; reference-type
/// carriers (e.g. a gRPC metadata object) satisfy the same requirement with a
/// non-mutating `set` — classes are more permissive than the `mutating` constraint.
///
/// Core always uses the lowercase key `"traceparent"`. Case-insensitivity of real
/// HTTP headers is the host adapter's responsibility, not the core SDK's.
public protocol Carrier {
    func get(_ key: String) -> String?
    mutating func set(_ key: String, _ value: String)
}

/// A simple `Dictionary`-backed carrier for use in tests and general HTTP-header scenarios.
///
/// `storage` is read-only from outside so callers can inspect written headers without
/// mutating them directly — only `set` (called via the `Carrier` protocol) writes.
public struct DictionaryCarrier: Carrier {
    public private(set) var storage: [String: String]

    public init(_ dict: [String: String] = [:]) {
        storage = dict
    }

    public func get(_ key: String) -> String? {
        storage[key]
    }

    public mutating func set(_ key: String, _ value: String) {
        storage[key] = value
    }
}
