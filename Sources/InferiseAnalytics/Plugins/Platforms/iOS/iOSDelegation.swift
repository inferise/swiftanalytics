//
//  iOSDelegation.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 4/7/21.
//

import Foundation

#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

    import UIKit

    // MARK: - Remote Notifications

    public protocol RemoteNotifications: Plugin {
        func declinedRemoteNotifications()
        func registeredForRemoteNotifications(deviceToken: Data)
        func failedToRegisterForRemoteNotification(error: Error?)
        func receivedRemoteNotification(userInfo: [AnyHashable: Any])
        func handleAction(identifier: String, userInfo: [String: Any])
    }

    extension RemoteNotifications {
        /// Default no-op implementation invoked when the user declines remote notifications.
        public func declinedRemoteNotifications() {}
        /// Default no-op implementation invoked when remote notification registration succeeds.
        public func registeredForRemoteNotifications(deviceToken: Data) {}
        /// Default no-op implementation invoked when remote notification registration fails.
        public func failedToRegisterForRemoteNotification(error: Error?) {}
        /// Default no-op implementation invoked when a remote notification payload is received.
        public func receivedRemoteNotification(userInfo: [AnyHashable: Any]) {}
        /// Default no-op implementation invoked when a notification action is handled.
        public func handleAction(identifier: String, userInfo: [String: Any]) {}
    }

    extension Analytics {
        /// Notifies plugins conforming to `RemoteNotifications` that remote notifications were declined.
        public func declinedRemoteNotifications() {
            apply { plugin in
                if let delegate = plugin as? RemoteNotifications {
                    delegate.declinedRemoteNotifications()
                }
            }
        }

        /// Stores the push device token and forwards registration success to plugins conforming to `RemoteNotifications`.
        /// - Parameter deviceToken: APNs device token data.
        public func registeredForRemoteNotifications(deviceToken: Data) {
            setDeviceToken(deviceToken.hexString)

            apply { plugin in
                if let delegate = plugin as? RemoteNotifications {
                    delegate.registeredForRemoteNotifications(deviceToken: deviceToken)
                }
            }
        }

        /// Forwards a remote notification registration failure to plugins conforming to `RemoteNotifications`.
        /// - Parameter error: Registration error, if provided by the system.
        public func failedToRegisterForRemoteNotification(error: Error?) {
            apply { plugin in
                if let delegate = plugin as? RemoteNotifications {
                    delegate.failedToRegisterForRemoteNotification(error: error)
                }
            }
        }

        /// Forwards an incoming remote notification payload to plugins conforming to `RemoteNotifications`.
        /// - Parameter userInfo: Remote notification payload dictionary.
        public func receivedRemoteNotification(userInfo: [AnyHashable: Any]) {
            apply { plugin in
                if let delegate = plugin as? RemoteNotifications {
                    delegate.receivedRemoteNotification(userInfo: userInfo)
                }
            }
        }

        /// Forwards a remote notification action to plugins conforming to `RemoteNotifications`.
        /// - Parameters:
        ///   - identifier: Identifier of the selected notification action.
        ///   - userInfo: Notification payload dictionary.
        public func handleAction(identifier: String, userInfo: [String: Any]) {
            apply { plugin in
                if let delegate = plugin as? RemoteNotifications {
                    delegate.handleAction(identifier: identifier, userInfo: userInfo)
                }
            }
        }
    }

    // MARK: - User Activity

    /// Protocol implemented by plugins that observe `NSUserActivity` continuation events.
    public protocol UserActivities {
        /// Called when the application continues a user activity.
        /// - Parameter activity: The `NSUserActivity` being continued.
        func continueUserActivity(_ activity: NSUserActivity)
    }

    extension UserActivities {
        /// Default no-op implementation for user activity continuation.
        func continueUserActivity(_ activity: NSUserActivity) {}
    }

    extension Analytics {
        /// Forwards a continued user activity to plugins conforming to `UserActivities` and tracks universal links.
        /// - Parameter activity: The `NSUserActivity` being continued.
        public func continueUserActivity(_ activity: NSUserActivity) {
            apply { plugin in
                if let delegate = plugin as? UserActivities {
                    delegate.continueUserActivity(activity)
                }
            }

            if activity.activityType == NSUserActivityTypeBrowsingWeb {
                if let url = activity.webpageURL {
                    self.openURL(url, options: ["title": activity.title ?? ""])
                }
            }
        }

        /// Tracks a deep link opened by `UIApplication` and converts `UIApplication.OpenURLOptionsKey` keys to strings.
        /// - Parameters:
        ///   - url: The URL opened by the application.
        ///   - options: Launch options provided by `UIApplication`.
        public func openURL(_ url: URL, options: [UIApplication.OpenURLOptionsKey: Any]) {
            var converted: [String: Any] = [:]
            for (key, value) in options {
                converted[String(describing: key)] = value
            }
            self.openURL(url, options: converted)
        }
    }

#endif
