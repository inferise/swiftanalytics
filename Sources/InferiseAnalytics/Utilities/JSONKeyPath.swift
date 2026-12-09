//
//  JSONKeyPath.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 3/19/21.
//

import Foundation

/// Strategy protocol for evaluating a segment of a ``JSONKeyPath`` against a dictionary payload.
protocol KeyPathHandler {
    /// Returns whether this handler should process `keyPath` for the given input value.
    func isHandled(_ keyPath: JSONKeyPath, forInput: Any?) -> Bool
    /// Evaluates `keyPath` against `input`, optionally resolving references against `reference`.
    func value(keyPath: JSONKeyPath, input: Any?, reference: Any?) -> Any?
}

public struct BasicHandler: KeyPathHandler {
    func value(keyPath: JSONKeyPath, input: Any?, reference: Any?) -> Any? {
        guard let input = input as? [String: Any] else { return nil }
        let result: Any? = if keyPath.remaining.isEmpty {
            input[keyPath.current]
        } else {
            if let nestedDict = input[keyPath.current] as? [String: Any] {
                nestedDict[keyPath: JSONKeyPath(keyPath.remainingPath)]
            } else {
                nil
            }
        }
        return result
    }

    func isHandled(_ keyPath: JSONKeyPath, forInput: Any?) -> Bool {
        true
    }
}

/// Dot-separated path used to traverse and mutate nested JSON dictionaries.
public struct JSONKeyPath {
    /// Leading path component currently being evaluated.
    var current: String
    /// Remaining nested path components after `current`.
    var remaining: [String]

    /// Remaining path components rejoined with `.` separators.
    var remainingPath: String {
        self.remaining.joined(separator: ".")
    }

    /// Parses a dot-delimited string into a ``JSONKeyPath``.
    /// - Parameter string: Dot-separated key path string (for example `"context.device.id"`).
    public init(_ string: String) {
        var components = string.components(separatedBy: ".")
        self.current = components.removeFirst()
        self.remaining = components
    }

    /// Registered key-path handlers ordered by evaluation priority.
    static var handlers: [KeyPathHandler] = [PathHandler(), IfHandler(), BasicHandler()]
    /// Prepends a custom handler ahead of built-in key-path handlers.
    static func register(_ handler: KeyPathHandler) {
        self.handlers.insert(handler, at: 0)
    }

    /// Selects the highest-priority handler able to evaluate `keyPath` on `input`.
    static func handlerFor(keyPath: Self, input: Any?) -> KeyPathHandler? {
        guard let input = input as? [String: Any] else { return nil }
        for item in self.handlers where item.isHandled(keyPath, forInput: input[keyPath.current]) {
            return item
        }
        return nil
    }
}

extension JSONKeyPath: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) {
        self.init(value)
    }

    public init(unicodeScalarLiteral value: String) {
        self.init(value)
    }

    public init(extendedGraphemeClusterLiteral value: String) {
        self.init(value)
    }
}

extension Dictionary where Key: StringProtocol, Value: Any {
    /// Resolves the value at `keyPath`, optionally referencing a separate payload dictionary.
    func value(keyPath: JSONKeyPath, reference: Any?) -> Any? {
        let handler = JSONKeyPath.handlerFor(keyPath: keyPath, input: self)
        let result = handler?.value(keyPath: keyPath, input: self, reference: reference)
        return result
    }

    /// Assigns or removes a nested value at `keyPath`, creating intermediate dictionaries as needed.
    mutating func setValue(_ value: Any?, keyPath: JSONKeyPath) {
        guard let key = keyPath.current as? Key else { return }

        if keyPath.remaining.isEmpty {
            if value.flattened() != nil, let typedValue = value as? Value {
                self[key] = typedValue
            } else {
                self.removeValue(forKey: key)
            }
        } else {
            if var nestedDict = self[key] as? [String: Any] {
                nestedDict[keyPath: JSONKeyPath(keyPath.remainingPath)] = value
                if let typedDict = nestedDict as? Value {
                    self[key] = typedDict
                }
            } else {
                // this nested key doesn't exist but we're not at the end of the chain, need to create it
                var nestedDict = [String: Any]()
                nestedDict[keyPath: JSONKeyPath(keyPath.remainingPath)] = value
                if let typedDict = nestedDict as? Value {
                    self[key] = typedDict
                }
            }
        }
    }

    /// Gets or sets the nested value at `keyPath`.
    /// - Parameter keyPath: Dot-separated path within the dictionary.
    public subscript(keyPath keyPath: JSONKeyPath) -> Any? {
        get { self.value(keyPath: keyPath, reference: nil) }
        set { self.setValue(newValue as Any, keyPath: keyPath) }
    }

    /// Gets or sets the nested value at `keyPath` using an optional reference payload for directive resolution.
    /// - Parameters:
    ///   - keyPath: Dot-separated path within the dictionary.
    ///   - reference: Optional reference dictionary for `@path` and `@if` directives.
    public subscript(keyPath keyPath: JSONKeyPath, reference reference: Any?) -> Any? {
        get { self.value(keyPath: keyPath, reference: reference) }
        set { self.setValue(newValue as Any, keyPath: keyPath) }
    }

    /// Returns whether a non-nil value exists at `keyPath`.
    /// - Parameters:
    ///   - keyPath: Dot-separated path to check.
    ///   - reference: Optional reference dictionary for directive evaluation.
    /// - Returns: `true` if resolving `keyPath` yields a non-nil value.
    public func exists(keyPath: JSONKeyPath, reference: Any? = nil) -> Bool {
        self.value(keyPath: keyPath, reference: reference) != nil
    }
}

extension String {
    /// Removes the leading `$.` JSONPath reference prefix from this string.
    var strippedReference: String {
        self.replacingOccurrences(of: "$.", with: "")
    }
}

// @if, @path, @template

struct IfHandler: KeyPathHandler {
    func isHandled(_ keyPath: JSONKeyPath, forInput: Any?) -> Bool {
        guard let input = forInput as? [String: Any] else { return false }
        if input["@if"] != nil {
            return true
        }
        return false
    }

    func value(keyPath: JSONKeyPath, input: Any?, reference: Any?) -> Any? {
        guard let input = input as? [String: Any] else { return nil }
        let current = input[keyPath.current] as? [String: Any]
        let conditional = current?["@if"] as? [String: Any]

        let isBlank = conditional?["blank"] != nil
        let isExists = conditional?["exists"] != nil

        let blank = conditional?[keyPath: "blank", reference: reference]
        let exists = conditional?[keyPath: "exists", reference: reference]
        let then = conditional?[keyPath: "then", reference: reference]
        let elseCase = conditional?[keyPath: "else", reference: reference]

        var result: Any?

        if isBlank {
            if blank == nil || (blank as? String)?.isEmpty == true {
                result = then
            } else {
                result = elseCase
            }
        } else if isExists {
            if exists != nil {
                result = then
            } else {
                result = elseCase
            }
        }

        return result
    }
}

struct PathHandler: KeyPathHandler {
    func isHandled(_ keyPath: JSONKeyPath, forInput: Any?) -> Bool {
        guard let input = forInput as? [String: Any] else { return false }
        if input["@path"] != nil {
            return true
        }
        return false
    }

    func value(keyPath: JSONKeyPath, input: Any?, reference: Any?) -> Any? {
        guard let input = input as? [String: Any] else { return nil }
        let current = input[keyPath.current] as? [String: Any]
        let path = (current?["@path"] as? String)?.strippedReference

        var result: Any?
        if let path, let reference = reference as? [String: Any] {
            result = reference[keyPath: JSONKeyPath(path)]
        }
        return result
    }
}
