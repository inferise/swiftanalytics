//
//  JSON.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/2/20.
//

import Foundation
import JSONSafeEncoding

extension JSONDecoder {
    /// Errors raised while decoding dates from JSON payloads.
    enum JSONDecodingError: Error {
        /// Date string could not be parsed as ISO-8601.
        case couldNotDecodeDate(String)
    }

    /// Shared decoder configured for ISO-8601 date strings.
    static var `default`: JSONDecoder {
        let decoder = JSONDecoder()

        decoder.dateDecodingStrategy = .custom { decoder throws -> Date in
            let stringDate = try decoder.singleValueContainer().decode(String.self)

            guard let date = stringDate.iso8601() else {
                throw JSONDecodingError.couldNotDecodeDate(stringDate)
            }

            return date
        }

        return decoder
    }
}

extension JSONSafeEncoder {
    /// Shared encoder configured for ISO-8601 dates and safe non-conforming floats.
    static var `default`: JSONSafeEncoder {
        let encoder = JSONSafeEncoder()

        encoder.dateEncodingStrategy = .custom { date, encoder in
            let stringDate = date.iso8601()
            var container = encoder.singleValueContainer()
            try container.encode(stringDate)
        }

        encoder.nonConformingFloatEncodingStrategy = JSON.jsonNonConformingNumberStrategy
        return encoder
    }
}

// MARK: - JSON Definition

/// Type-safe representation of an arbitrary JSON value.
public enum JSON: Equatable {
    /// JSON `null` literal.
    case null
    /// JSON boolean value.
    case bool(Bool)
    /// JSON numeric value stored as `Decimal`.
    case number(Decimal)
    /// JSON string value.
    case string(String)
    /// JSON array of nested ``JSON`` values.
    case array([Self])
    /// JSON object mapping string keys to nested ``JSON`` values.
    case object([String: Self])

    /// Strategy applied when encoding `NaN` or infinity floating-point numbers.
    static var jsonNonConformingNumberStrategy: JSONSafeEncoder.NonConformingFloatEncodingStrategy = .zero

    /// Errors thrown when constructing or mutating ``JSON`` values.
    enum JSONError: Error {
        /// Unknown conversion failure.
        case unknown
        /// Supplied Swift type cannot be represented as JSON.
        case nonJSONType(type: String)
        /// Operation was invoked on an incompatible ``JSON`` case.
        case incorrectType
    }

    /// Creates a JSON object from a `[String: Any]` dictionary.
    /// - Parameter object: Source dictionary.
    /// - Throws: ``JSONError/nonJSONType(type:)`` if any nested value cannot be serialized.
    public init(_ object: [String: Any]) throws {
        self = try .object(object.mapValues(Self.init))
    }

    /// Creates an optional JSON object from an optional `[String: Any]` dictionary.
    /// - Parameter object: Optional source dictionary.
    /// - Throws: ``JSONError/nonJSONType(type:)`` if any nested value cannot be serialized.
    public init?(nilOrObject object: [String: Any]?) throws {
        guard let object else { return nil }
        try self.init(object)
    }

    /// Creates a JSON value by encoding an `Encodable` type.
    /// - Parameter value: Encodable value to convert.
    /// - Throws: Encoding or JSON conversion errors.
    public init<T: Encodable>(with value: T) throws {
        let encoder = JSONSafeEncoder.default
        let json = try encoder.encode(value)
        let output = try JSONSerialization.jsonObject(with: json, options: .fragmentsAllowed)
        try self.init(output)
    }

    /// Creates a JSON value from an untyped Foundation or Swift primitive.
    /// - Parameter value: Value to convert into a ``JSON`` case.
    /// - Throws: ``JSONError/nonJSONType(type:)`` when `value` cannot be serialized.
    public init(_ value: Any) throws {
        switch value {
        case _ as NSNull:
            self = .null
        case let number as NSNumber:
            if number.isBool() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.decimalValue)
            }
        // swiftformat:disable:next typeSugar
        case Optional<Any>.none:
            self = .null
        case let date as Date:
            self = .string(date.iso8601())
        case let url as URL:
            self = .string(url.absoluteString)
        case let string as String:
            self = .string(string)
        case let bool as Bool:
            self = .bool(bool)
        case let aSet as Set<AnyHashable>:
            self = try .array(aSet.map(Self.init))
        case let array as [Any]:
            self = try .array(array.map(Self.init))
        case let object as [String: Any]:
            self = try .object(object.mapValues(Self.init))
        case let json as Self:
            self = json
        case let codable as Codable:
            self = try Self(with: codable)
        default:
            throw JSONError.nonJSONType(type: "\(value.self)")
        }
    }
}

// MARK: - Codable Conformance

extension JSON: Codable {
    /// Encodes this JSON value into a single-value container.
    /// - Parameter encoder: Target encoder.
    /// - Throws: Encoding errors from the underlying container.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let bool):
            try container.encode(bool)
        case .number(let number):
            try container.encode(number)
        case .string(let string):
            try container.encode(string)
        case .array(let array):
            try container.encode(array)
        case .object(let object):
            try container.encode(object)
        }
    }

    /// Decodes a JSON value from a single-value container.
    /// - Parameter decoder: Source decoder.
    /// - Throws: `DecodingError.dataCorruptedError` if the value is not valid JSON.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = Self.decodeSingleValue(Bool.self, from: container) {
            self = .bool(bool)
        } else if let number = Self.decodeSingleValue(Decimal.self, from: container) {
            self = .number(number)
        } else if let string = Self.decodeSingleValue(String.self, from: container) {
            self = .string(string)
        } else if let array = Self.decodeSingleValue([JSON].self, from: container) {
            self = .array(array)
        } else if let object = Self.decodeSingleValue([String: JSON].self, from: container) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid JSON value!")
        }
    }

    private static func decodeSingleValue<T: Decodable>(
        _ type: T.Type,
        from container: SingleValueDecodingContainer
    ) -> T? {
        do {
            return try container.decode(type)
        } catch {
            return nil
        }
    }
}

extension Encodable {
    /// Encodes this value as a pretty-printed JSON string.
    /// - Returns: Formatted JSON string, or the error description if encoding fails.
    public func prettyPrint() -> String {
        self.toString(pretty: true)
    }

    /// Encodes this value as a compact JSON string.
    /// - Returns: Compact JSON string, or the error description if encoding fails.
    public func toString() -> String {
        self.toString(pretty: false)
    }

    /// Encodes this value as a JSON string.
    /// - Parameter pretty: When `true`, enables pretty-printed formatting.
    /// - Returns: JSON string, or the error description if encoding fails.
    public func toString(pretty: Bool) -> String {
        var returnString = ""
        do {
            let encoder = JSONSafeEncoder.default
            if pretty {
                encoder.outputFormatting = .prettyPrinted
            }

            let json = try encoder.encode(self)
            if let printed = String(data: json, encoding: .utf8) {
                returnString = printed
            }
        } catch {
            returnString = error.localizedDescription
        }
        return returnString
    }
}

extension NSNumber {
    private static let trueValue = NSNumber(value: true)
    private static let trueObjCType = trueValue.objCType
    private static let falseValue = NSNumber(value: false)
    private static let falseObjCType = falseValue.objCType

    /// Indicates whether this `NSNumber` represents a bridged boolean value rather than a number.
    /// - Returns: `true` if backed by `CFBoolean` / `Bool`.
    func isBool() -> Bool {
        let type = self.objCType
        if (compare(Self.trueValue) == .orderedSame && type == Self.trueObjCType) ||
            (compare(Self.falseValue) == .orderedSame && type == Self.falseObjCType) {
            return true
        }
        return false
    }
}
