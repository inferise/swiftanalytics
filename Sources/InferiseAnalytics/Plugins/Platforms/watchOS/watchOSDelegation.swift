//
//  watchOSDelegation.swift
//
//
//  Created by Brandon Sneed on 6/24/21.
//

#if os(watchOS)

    import Foundation
    import WatchKit

    // MARK: - Remote Notifications

    public protocol RemoteNotifications: Plugin {
        func registeredForRemoteNotifications(deviceToken: Data)
        func failedToRegisterForRemoteNotification(error: Error?)
        func receivedRemoteNotification(userInfo: [AnyHashable: Any])
    }

    extension RemoteNotifications {
        /// Default no-op implementation invoked when remote notification registration succeeds.
        public func registeredForRemoteNotifications(deviceToken: Data) {}
        /// Default no-op implementation invoked when remote notification registration fails.
        public func failedToRegisterForRemoteNotification(error: Error?) {}
        /// Default no-op implementation invoked when a remote notification payload is received.
        public func receivedRemoteNotification(userInfo: [AnyHashable: Any]) {}
    }

    extension Analytics {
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
    }

#endif
