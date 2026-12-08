//
//  Deprecations.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/9/20.
//

import Foundation

// MARK: - Deprecations from previous lib

extension Analytics {
    /// NOTE: these have been replaced by a property
    @available(*, deprecated)
    func enable() {}

    /// Deprecated no-op replaced by the `enabled` property.
    @available(*, deprecated)
    func disable() {}
}

extension Configuration {
//    class UIBackgroundTaskIdentifier { }
//    func seg_beginBackgroundTaskWithName(taskName: String?, expirationHandler: () -> (Void)) -> UIBackgroundTaskIdentifier {
//        return UIBackgroundTaskIdentifier()
//    }
//
//    func seg_endBackgroundTask(identifier: UIBackgroundTaskIdentifier) {
//        // ...
//    }
}
