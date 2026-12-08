//
//  iso8601.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/8/20.
//

import Foundation

/// Namespace holding the shared ISO-8601 date formatter configured with fractional seconds.
enum InferiseISO8601DateFormatter {
    /// Shared `ISO8601DateFormatter` instance emitting and parsing fractional seconds.
    static let shared: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions.update(with: .withFractionalSeconds)
        return formatter
    }()
}

extension Date {
    /// Formats this date as an ISO-8601 string with fractional seconds.
    func iso8601() -> String {
        InferiseISO8601DateFormatter.shared.string(from: self)
    }
}

extension String {
    /// Parses an ISO-8601 string (with fractional seconds) into a `Date`, if valid.
    func iso8601() -> Date? {
        InferiseISO8601DateFormatter.shared.date(from: self)
    }
}
