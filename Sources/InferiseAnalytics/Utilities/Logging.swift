//
//  Logging.swift
//
//
//  Created by Brandon Sneed on 3/9/23.
//

import Foundation

extension Analytics {
    public enum LogKind: CustomStringConvertible, CustomDebugStringConvertible {
        case error
        case warning
        case debug
        case none

        public var description: String {
            self.string
        }

        public var debugDescription: String {
            self.string
        }

        var string: String {
            switch self {
            case .error:
                "SEG_ERROR: "
            case .warning:
                "SEG_WARNING: "
            case .debug:
                "SEG_DEBUG: "
            case .none:
                "SEG_INFO: "
            }
        }
    }

    /// Logs an informational message through the analytics console logger.
    /// - Parameter message: Message text to log.
    public func log(message: String) {
        Self.inferiseLog(message: message, kind: .none)
    }

    /// Emits a prefixed diagnostic message when debug logging is enabled in `DEBUG` builds.
    /// - Parameters:
    ///   - message: Message text to log.
    ///   - kind: Severity prefix category for the log entry.
    static public func inferiseLog(message: String, kind: LogKind) {
        #if DEBUG
            if debugLogsEnabled {
                // swiftlint:disable:next no_print
                print("\(kind)\(message)")
            }
        #endif
    }
}
