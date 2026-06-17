enum AnyValue: Codable, Equatable {
    case string(String)
    case int(Int64)
    case bool(Bool)
    case double(Double)

    private enum CodingKeys: String, CodingKey {
        case stringValue
        case intValue
        case boolValue
        case doubleValue
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .string(let v):
            try container.encode(v, forKey: .stringValue)
        case .int(let v):
            // Contract: intValue encodes as a decimal string, never a JSON number.
            try container.encode(String(v), forKey: .intValue)
        case .bool(let v):
            try container.encode(v, forKey: .boolValue)
        case .double(let v):
            try container.encode(v, forKey: .doubleValue)
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let v = try container.decodeIfPresent(String.self, forKey: .stringValue) {
            self = .string(v)
        } else if let s = try container.decodeIfPresent(String.self, forKey: .intValue) {
            guard let v = Int64(s) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .intValue,
                    in: container,
                    debugDescription: "intValue is not a valid Int64 decimal string: \(s)"
                )
            }
            self = .int(v)
        } else if let v = try container.decodeIfPresent(Bool.self, forKey: .boolValue) {
            self = .bool(v)
        } else if let v = try container.decodeIfPresent(Double.self, forKey: .doubleValue) {
            self = .double(v)
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "AnyValue: none of stringValue/intValue/boolValue/doubleValue found"
                )
            )
        }
    }
}

struct KeyValue: Codable, Equatable {
    let key: String
    let value: AnyValue

    init(_ key: String, string: String) {
        self.key = key
        self.value = .string(string)
    }

    init(key: String, value: AnyValue) {
        self.key = key
        self.value = value
    }
}
