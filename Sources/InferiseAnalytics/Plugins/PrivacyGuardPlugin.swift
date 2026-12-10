//
//  PrivacyGuardPlugin.swift
//  InferiseAnalytics
//

import Foundation

/// Opt-in `.before` plugin that enforces interaction-only telemetry hygiene.
///
/// `PrivacyGuardPlugin` recursively inspects event `properties` and `traits`
/// (on `identify` and `group` events by default) before events reach destinations, stripping:
/// - Properties whose keys match exact denied names (such as `prompt`, `text`,
///   `promptLength`, `charCount`, `path`, `email`, or `workspaceName`).
/// - Properties whose keys contain denied text-bearing fragments (such as
///   `prompt`, `transcript`, `response`, or `message`) when carrying string or
///   nested container values, while allowing safe numeric/boolean metadata like
///   `promptCount` or `responseLatencyMs`.
/// - String values that look like filesystem paths or `file://` URLs, contain
///   newlines, or exceed `maxStringLength`.
///
/// Violations are always stripped in both Debug and Release builds. When
/// `assertInDebug` is `true`, violations also trigger `assertionFailure` in
/// `#if DEBUG` builds without logging the offending value.
public final class PrivacyGuardPlugin: EventPlugin {
    /// Categorizes why a field was removed by ``PrivacyGuardPlugin``.
    public enum ViolationReason: String, Equatable, Sendable {
        /// Key matched an exact entry in ``PrivacyGuardPlugin/deniedKeys``.
        case deniedKey
        /// Key contained an entry from ``PrivacyGuardPlugin/deniedKeyFragments`` with a string or nested value.
        case deniedKeyFragment
        /// String value matched a filesystem path or `file://` URL pattern.
        case pathLikeString
        /// String value contained newline characters indicating free-form text or code.
        case multilineString
        /// String value exceeded ``PrivacyGuardPlugin/maxStringLength``.
        case oversizedString
    }

    /// Describes a single stripped property or array element without echoing its value.
    public struct Violation: Equatable, Sendable, CustomStringConvertible {
        /// Event name, screen title, or event type where the violation occurred.
        public let eventName: String
        /// Dot-delimited field path of the stripped value (for example `properties.userPrompt`).
        public let keyPath: String
        /// Reason the field was removed.
        public let reason: ViolationReason

        /// Creates a violation record.
        /// - Parameters:
        ///   - eventName: Event name, screen title, or event type.
        ///   - keyPath: Dot-delimited path to the stripped field.
        ///   - reason: Reason the field was stripped.
        public init(eventName: String, keyPath: String, reason: ViolationReason) {
            self.eventName = eventName
            self.keyPath = keyPath
            self.reason = reason
        }

        /// Human-readable diagnostic string that intentionally omits any raw user value.
        public var description: String {
            "PrivacyGuardPlugin stripped '\(self.keyPath)' on event '\(self.eventName)' (reason: \(self.reason.rawValue))."
        }
    }

    /// Default exact lowercased property keys that are always stripped regardless of value type.
    public static let defaultDeniedKeys: Set<String> = [
        "answer",
        "answertext",
        "apikey",
        "authorization",
        "body",
        "charactercount",
        "charcount",
        "code",
        "content",
        "contents",
        "description",
        "diff",
        "dir",
        "directory",
        "email",
        "filename",
        "filepath",
        "folder",
        "fullname",
        "message",
        "messages",
        "output",
        "password",
        "patch",
        "path",
        "projectname",
        "prompt",
        "promptlength",
        "prompts",
        "prompttext",
        "question",
        "questiontext",
        "reply",
        "replytext",
        "reponame",
        "response",
        "secret",
        "snippet",
        "sourcecode",
        "text",
        "token",
        "transcript",
        "uri",
        "url",
        "username",
        "workspacename",
    ]

    /// Default lowercased key fragments stripped when carrying a string, array, or object value.
    public static let defaultDeniedKeyFragments: Set<String> = [
        "answertext",
        "apikey",
        "body",
        "content",
        "diff",
        "directory",
        "email",
        "filename",
        "filepath",
        "message",
        "output",
        "password",
        "projectname",
        "prompt",
        "questiontext",
        "replytext",
        "reponame",
        "response",
        "secret",
        "snippet",
        "token",
        "transcript",
        "workspacename",
    ]

    /// Default filesystem path prefixes treated as sensitive local paths.
    private static let pathPrefixes: [String] = [
        "~/",
        "/Users/",
        "/Volumes/",
        "/home/",
        "/private/",
        "/var/",
        "/tmp/",
        "/opt/",
        "/etc/",
        "/Applications/",
        "/Library/",
    ]

    /// Timeline stage at which this plugin executes.
    public let type: PluginType

    /// Owning analytics client reference.
    public weak var analytics: Analytics?

    /// Lowercased exact property keys stripped regardless of value type.
    public let deniedKeys: Set<String>

    /// Lowercased key substrings stripped when paired with string or container values.
    public let deniedKeyFragments: Set<String>

    /// Lowercased exact property keys explicitly exempted from key and fragment checks.
    public let allowedKeys: Set<String>

    /// Maximum permitted character count for any string property value.
    public let maxStringLength: Int

    /// Whether to sanitize `IdentifyEvent.traits` and `GroupEvent.traits` in addition to event properties.
    public let sanitizeTraits: Bool

    /// Whether violations trigger `assertionFailure` in `#if DEBUG` builds.
    public let assertInDebug: Bool

    /// Optional callback invoked for each stripped field.
    public let onViolation: ((Violation) -> Void)?

    /// Creates a privacy guard plugin.
    /// - Parameters:
    ///   - type: Timeline stage to run in. Defaults to `.before`.
    ///   - deniedKeys: Exact keys (case-insensitive) stripped regardless of value type.
    ///   - deniedKeyFragments: Substrings (case-insensitive) stripped when carrying string or nested values.
    ///   - allowedKeys: Exact keys (case-insensitive) exempted from key and fragment denylists.
    ///   - maxStringLength: Maximum allowed length for string values. Defaults to `128`.
    ///   - sanitizeTraits: When `true`, also sanitizes `identify` and `group` traits. Defaults to `true`.
    ///   - assertInDebug: When `true`, triggers `assertionFailure` in `DEBUG` builds on any violation.
    ///   - onViolation: Optional observer notified whenever a field is stripped.
    public init(
        type: PluginType = .before,
        deniedKeys: Set<String> = PrivacyGuardPlugin.defaultDeniedKeys,
        deniedKeyFragments: Set<String> = PrivacyGuardPlugin.defaultDeniedKeyFragments,
        allowedKeys: Set<String> = [],
        maxStringLength: Int = 128,
        sanitizeTraits: Bool = true,
        assertInDebug: Bool = true,
        onViolation: ((Violation) -> Void)? = nil
    ) {
        self.type = type
        self.deniedKeys = Set(deniedKeys.map { $0.lowercased() })
        self.deniedKeyFragments = Set(deniedKeyFragments.map { $0.lowercased() })
        self.allowedKeys = Set(allowedKeys.map { $0.lowercased() })
        self.maxStringLength = max(0, maxStringLength)
        self.sanitizeTraits = sanitizeTraits
        self.assertInDebug = assertInDebug
        self.onViolation = onViolation
    }

    /// Sanitizes properties on outgoing track events.
    /// - Parameter event: Incoming track event.
    /// - Returns: Track event with unsafe properties stripped.
    public func track(event: TrackEvent) -> TrackEvent? {
        guard let properties = event.properties else { return event }
        var sanitized = event
        sanitized.properties = self.sanitizeContainer(
            properties,
            eventName: event.event,
            rootKeyPath: "properties"
        )
        return sanitized
    }

    /// Sanitizes properties on outgoing screen events.
    /// - Parameter event: Incoming screen event.
    /// - Returns: Screen event with unsafe properties stripped.
    public func screen(event: ScreenEvent) -> ScreenEvent? {
        guard let properties = event.properties else { return event }
        var sanitized = event
        let eventName = event.name ?? "screen"
        sanitized.properties = self.sanitizeContainer(
            properties,
            eventName: eventName,
            rootKeyPath: "properties"
        )
        return sanitized
    }

    /// Sanitizes traits on outgoing identify events when ``sanitizeTraits`` is enabled.
    /// - Parameter event: Incoming identify event.
    /// - Returns: Identify event, sanitized if ``sanitizeTraits`` is `true`.
    public func identify(event: IdentifyEvent) -> IdentifyEvent? {
        guard self.sanitizeTraits, let traits = event.traits else { return event }
        var sanitized = event
        sanitized.traits = self.sanitizeContainer(
            traits,
            eventName: "identify",
            rootKeyPath: "traits"
        )
        return sanitized
    }

    /// Sanitizes traits on outgoing group events when ``sanitizeTraits`` is enabled.
    /// - Parameter event: Incoming group event.
    /// - Returns: Group event, sanitized if ``sanitizeTraits`` is `true`.
    public func group(event: GroupEvent) -> GroupEvent? {
        guard self.sanitizeTraits, let traits = event.traits else { return event }
        var sanitized = event
        sanitized.traits = self.sanitizeContainer(
            traits,
            eventName: "group",
            rootKeyPath: "traits"
        )
        return sanitized
    }

    // MARK: - Private Sanitization

    private func sanitizeContainer(_ json: JSON, eventName: String, rootKeyPath: String) -> JSON {
        var violations: [Violation] = []
        let sanitized = self.sanitizeValue(
            json,
            eventName: eventName,
            keyPath: rootKeyPath,
            violations: &violations
        ) ?? .object([:])

        for violation in violations {
            self.report(violation: violation)
        }

        return sanitized
    }

    private func sanitizeValue(
        _ value: JSON,
        eventName: String,
        keyPath: String,
        violations: inout [Violation]
    ) -> JSON? {
        switch value {
        case .null, .bool, .number:
            return value
        case .string(let text):
            if let reason = self.stringViolationReason(text) {
                violations.append(Violation(eventName: eventName, keyPath: keyPath, reason: reason))
                return nil
            }
            return value
        case .array(let elements):
            var cleanElements: [JSON] = []
            cleanElements.reserveCapacity(elements.count)
            for (index, element) in elements.enumerated() {
                let elementPath = "\(keyPath)[\(index)]"
                if let clean = self.sanitizeValue(
                    element,
                    eventName: eventName,
                    keyPath: elementPath,
                    violations: &violations
                ) {
                    cleanElements.append(clean)
                }
            }
            return .array(cleanElements)
        case .object(let dictionary):
            var cleanObject: [String: JSON] = [:]
            cleanObject.reserveCapacity(dictionary.count)
            for key in dictionary.keys.sorted() {
                guard let entryValue = dictionary[key] else { continue }
                let entryPath = "\(keyPath).\(key)"
                if let keyReason = self.keyViolationReason(key: key, value: entryValue) {
                    violations.append(Violation(eventName: eventName, keyPath: entryPath, reason: keyReason))
                    continue
                }
                if let clean = self.sanitizeValue(
                    entryValue,
                    eventName: eventName,
                    keyPath: entryPath,
                    violations: &violations
                ) {
                    cleanObject[key] = clean
                }
            }
            return .object(cleanObject)
        }
    }

    private func keyViolationReason(key: String, value: JSON) -> ViolationReason? {
        let normalized = key.lowercased()
        if self.allowedKeys.contains(normalized) {
            return nil
        }
        if self.deniedKeys.contains(normalized) {
            return .deniedKey
        }

        switch value {
        case .string, .array, .object:
            if self.deniedKeyFragments.contains(where: { normalized.contains($0) }) {
                return .deniedKeyFragment
            }
        case .null, .bool, .number:
            break
        }

        return nil
    }

    private func stringViolationReason(_ text: String) -> ViolationReason? {
        if self.isPathLike(text) {
            return .pathLikeString
        }
        if text.contains("\n") || text.contains("\r") {
            return .multilineString
        }
        if text.count > self.maxStringLength {
            return .oversizedString
        }
        return nil
    }

    private func isPathLike(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        if lowercased.hasPrefix("file://") {
            return true
        }
        if Self.pathPrefixes.contains(where: { text.hasPrefix($0) }) {
            return true
        }
        // Match Windows absolute paths such as "C:\..." or "D:/..."
        if text.count >= 3 {
            let chars = Array(text.prefix(3))
            if chars[0].isASCII && chars[0].isLetter && chars[1] == ":" && (chars[2] == "\\" || chars[2] == "/") {
                return true
            }
        }
        return false
    }

    private func report(violation: Violation) {
        self.onViolation?(violation)
        #if DEBUG
            if self.assertInDebug {
                assertionFailure(violation.description)
            }
        #endif
    }
}
