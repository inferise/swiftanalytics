//
//  JSON+Mutation.swift
//  InferiseAnalytics
//

import Foundation

// MARK: - Value Extraction & Conformance

extension JSON {
    private func rawValue() -> Any {
        let result: Any? = switch self {
        case .null:
            NSNull()
        case .bool(let value):
            value
        case .number(let value):
            value as NSDecimalNumber
        case .string(let value):
            value
        case .array(let value):
            value.map { item in
                item.rawValue()
            }
        case .object(let value):
            value.mapValues { item in
                item.rawValue()
            }
        }
        return result as Any
    }

    /// Decodes a JSON object into a `Decodable` type.
    /// - Returns: Decoded value, or `nil` if decoding fails.
    public func codableValue<T: Decodable>() -> T? {
        guard let dict = dictionaryValue else { return nil }
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: dict)
            return try JSONDecoder.default.decode(T.self, from: jsonData)
        } catch {
            Analytics.inferiseLog(message: "Unable to decode JSON to \(T.self): \(error)", kind: .error)
            return nil
        }
    }

    /// Optional is load-bearing here: nil means "not a .bool case", distinct from a
    /// real `false` payload value.
    /// Boolean value if this JSON node is `.bool`, otherwise `nil`.
    public var boolValue: Bool? { // swiftlint:disable:this discouraged_optional_boolean
        switch self {
        case .bool(let value):
            value
        default:
            nil
        }
    }

    /// `Decimal` value if this JSON node is `.number`, otherwise `nil`.
    public var decimalValue: Decimal? {
        switch self {
        case .number(let value):
            value
        default:
            nil
        }
    }

    /// `Int` value if this JSON node is `.number`, otherwise `nil`.
    public var intValue: Int? {
        switch self {
        case .number(let value):
            (value as NSDecimalNumber).intValue
        default:
            nil
        }
    }

    /// `UInt` value if this JSON node is `.number`, otherwise `nil`.
    public var uintValue: UInt? {
        switch self {
        case .number(let value):
            (value as NSDecimalNumber).uintValue
        default:
            nil
        }
    }

    /// `Float` value if this JSON node is `.number`, otherwise `nil`.
    public var floatValue: Float? {
        switch self {
        case .number(let value):
            (value as NSDecimalNumber).floatValue
        default:
            nil
        }
    }

    /// `Double` value if this JSON node is `.number`, otherwise `nil`.
    public var doubleValue: Double? {
        switch self {
        case .number(let value):
            (value as NSDecimalNumber).doubleValue
        default:
            nil
        }
    }

    /// `String` value if this JSON node is `.string`, otherwise `nil`.
    public var stringValue: String? {
        switch self {
        case .string(let value):
            value
        default:
            nil
        }
    }

    /// Foundation array representation if this JSON node is `.array`, otherwise `nil`.
    public var arrayValue: [Any]? {
        switch self {
        case .array(let value):
            value.map { item in
                item.rawValue()
            }
        default:
            nil
        }
    }

    /// Foundation dictionary representation if this JSON node is `.object`, otherwise `nil`.
    public var dictionaryValue: [String: Any]? {
        switch self {
        case .object(let value):
            value.mapValues { item in
                item.rawValue()
            }
        default:
            nil
        }
    }
}

// MARK: - Mutation

extension JSON {
    /// Maps keys supplied in `["Old": "New"]` format, with an optional value transformer.
    /// - Parameters:
    ///   - keys: Dictionary mapping old key names to new key names.
    ///   - valueTransform: Optional transformer invoked with the final key name and value.
    /// - Returns: A new ``JSON`` object with transformed keys and values.
    /// - Throws: Serialization errors if the transformed dictionary cannot be encoded.
    public func mapTransform(
        _ keys: [String: String],
        valueTransform: ((_ key: String, _ value: Any) -> Any)? = nil
    ) throws -> JSON {
        guard let dict = self.dictionaryValue else { return self }
        let mapped = try dict.mapTransform(keys, valueTransform: valueTransform)
        return try JSON(mapped)
    }

    /// Appends a value to a JSON array and returns the updated array.
    /// - Parameter value: Value to append.
    /// - Returns: Updated ``JSON`` array.
    /// - Throws: ``JSONError/incorrectType`` or serialization errors.
    public func add(value: Any) throws -> JSON? {
        var result: JSON?
        switch self {
        case .array:
            var newArray = [Any]()
            if let existing = arrayValue {
                newArray.append(contentsOf: existing)
            }
            newArray.append(value)
            result = try JSON(newArray)
        default:
            throw JSONError.incorrectType
        }
        return result
    }

    /// Inserts or replaces a key-value pair in a JSON object and returns the updated object.
    /// - Parameters:
    ///   - value: Value to insert.
    ///   - key: Target key name.
    /// - Returns: Updated ``JSON`` object.
    /// - Throws: ``JSONError/incorrectType`` or serialization errors.
    public func add(value: Any, forKey key: String) throws -> JSON? {
        var result: JSON?
        switch self {
        case .object:
            var newObject = [String: Any]()
            if let existing = dictionaryValue {
                newObject = existing
            }
            newObject[key] = value
            result = try JSON(newObject)
        default:
            throw JSONError.incorrectType
        }
        return result
    }

    /// Removes a key-value pair from a JSON object and returns the updated object.
    /// - Parameter key: Key to remove.
    /// - Returns: Updated ``JSON`` object.
    /// - Throws: ``JSONError/incorrectType`` or serialization errors.
    public func remove(key: String) throws -> JSON? {
        var result: JSON?
        switch self {
        case .object:
            var newObject = [String: Any]()
            if let existing = dictionaryValue {
                newObject = existing
            }
            newObject.removeValue(forKey: key)
            result = try JSON(newObject)
        default:
            throw JSONError.incorrectType
        }
        return result
    }

    /// Accesses a specific element in a JSON array.
    /// - Parameter index: Zero-based array index.
    /// - Returns: Element at `index`, or `nil` if out of bounds or not an array.
    public subscript(index: Int) -> JSON? {
        switch self {
        case .array(let value):
            if index < value.count {
                return value[index]
            }
        default:
            break
        }
        return nil
    }

    /// Accesses a value in a JSON object by key.
    /// - Parameter key: Object key name.
    /// - Returns: Nested ``JSON`` value, or `nil` if missing or not an object.
    public subscript(key: String) -> JSON? {
        switch self {
        case .object(let value):
            return value[key]
        default:
            break
        }
        return nil
    }

    /// Accesses or mutates a value within a JSON object using a dotted key path.
    /// - Parameter keyPath: Key path describing the nested field.
    /// - Returns: Typed value at `keyPath`, or `nil` if unavailable.
    public subscript<T: Codable>(keyPath keyPath: JSONKeyPath) -> T? {
        get {
            var result: T?
            switch self {
            case .object:
                if let dict = dictionaryValue {
                    let value = dict[keyPath: keyPath]
                    if let nestedDict = value as? [String: Any] {
                        do {
                            let jsonData = try JSONSerialization.data(withJSONObject: nestedDict)
                            result = try JSONDecoder.default.decode(T.self, from: jsonData)
                        } catch {
                            Analytics.inferiseLog(
                                message: "Unable to decode object (\(keyPath)) to a Codable: \(error)",
                                kind: .error
                            )
                        }
                        if result == nil {
                            result = nestedDict as? T
                        }
                    } else {
                        result = value as? T
                    }
                }
            default:
                break
            }
            return result
        }

        set(newValue) {
            switch self {
            case .object:
                if var dict: [String: Any] = dictionaryValue {
                    let json = self.convertToJSON(newValue)
                    if let json {
                        dict[keyPath: keyPath] = json
                        do {
                            self = try JSON(dict)
                        } catch {
                            Analytics.inferiseLog(
                                message: "Unable to serialize updated JSON for keyPath \(keyPath): \(error)",
                                kind: .error
                            )
                        }
                    }
                }
            default:
                break
            }
        }
    }

    /// Retrieves a typed value at the specified key path.
    /// - Parameter keyPath: Dotted key path (for example `context.device.ip`).
    /// - Returns: Typed value if present, otherwise `nil`.
    public func value<T: Codable>(forKeyPath keyPath: JSONKeyPath) -> T? {
        self[keyPath: keyPath]
    }

    /// Sets a typed value at the specified key path.
    /// - Parameters:
    ///   - value: Value to assign.
    ///   - keyPath: Dotted key path (for example `context.device.ip`).
    public mutating func setValue<T: Codable>(_ value: T?, forKeyPath keyPath: JSONKeyPath) {
        self[keyPath: keyPath] = value
    }

    private func convertToJSON<T: Encodable>(_ value: T?) -> JSON? {
        do {
            return try JSON(value as Any)
        } catch {
            do {
                return try JSON(with: value)
            } catch {
                Analytics.inferiseLog(message: "Unable to convert value to JSON: \(error)", kind: .error)
                return nil
            }
        }
    }
}

// MARK: - Dictionary Helpers

extension Dictionary where Key == String, Value == Any {
    /// Recursively renames keys and optionally transforms leaf values in a dictionary.
    /// - Parameters:
    ///   - keys: Mapping from old key names to new key names.
    ///   - valueTransform: Optional leaf value transformer.
    /// - Returns: Transformed dictionary.
    /// - Throws: Errors raised while recursively mapping nested dictionaries.
    public func mapTransform(
        _ keys: [String: String],
        valueTransform: ((_ key: Key, _ value: Value) -> Any)? = nil
    ) throws -> [Key: Value] {
        let mappedPairs: [(Key, Value)] = try self.map { key, value in
            var newKey = key
            var newValue = value

            if let mappedKey = keys[key] {
                newKey = mappedKey
            }

            if let dictValue = value as? [Key: Value] {
                newValue = try dictValue.mapTransform(keys, valueTransform: valueTransform)
            } else if let arrayValue = value as? [Value] {
                newValue = try arrayValue.map { item -> Value in
                    if let dictValue = item as? [Key: Value] {
                        return try dictValue.mapTransform(keys, valueTransform: valueTransform)
                    }
                    return item
                }
            }

            if !(newValue is [Key: Value]), let transform = valueTransform {
                newValue = transform(newKey, newValue)
            }

            return (newKey, newValue)
        }

        return Dictionary(uniqueKeysWithValues: mappedPairs)
    }
}
