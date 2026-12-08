//
//  macOSLifecycleMonitor.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 1/4/21.
//

#if os(macOS)
    import Cocoa

    /// Lifecycle callbacks delivered to plugins on macOS.
    public protocol macOSLifecycle { // swiftlint:disable:this type_name
        /// Called after the application resigns active status.
        func applicationDidResignActive()
        /// Called after the application finishes launching.
        /// - Parameter launchOptions: Notification user-info dictionary from launch, if present.
        func application(didFinishLaunchingWithOptions launchOptions: [String: Any]?)
        /// Called immediately before the application becomes active.
        func applicationWillBecomeActive()
        /// Called after the application becomes active.
        func applicationDidBecomeActive()
        /// Called immediately before the application is hidden.
        func applicationWillHide()
        /// Called after the application is hidden.
        func applicationDidHide()
        /// Called after the application is unhidden.
        func applicationDidUnhide()
        /// Called after the application updates its windows.
        func applicationDidUpdate()
        /// Called immediately before the application finishes launching.
        func applicationWillFinishLaunching()
        /// Called immediately before the application resigns active status.
        func applicationWillResignActive()
        /// Called immediately before the application is unhidden.
        func applicationWillUnhide()
        /// Called immediately before the application updates its windows.
        func applicationWillUpdate()
        /// Called immediately before the application terminates.
        func applicationWillTerminate()
        /// Called when the configuration of attached displays changes.
        func applicationDidChangeScreenParameters()
    }

    extension macOSLifecycle {
        /// Default no-op implementation for `applicationDidResignActive()`.
        public func applicationDidResignActive() {}
        /// Default no-op implementation for `application(didFinishLaunchingWithOptions:)`.
        public func application(didFinishLaunchingWithOptions launchOptions: [String: Any]?) {}
        /// Default no-op implementation for `applicationWillBecomeActive()`.
        public func applicationWillBecomeActive() {}
        /// Default no-op implementation for `applicationDidBecomeActive()`.
        public func applicationDidBecomeActive() {}
        /// Default no-op implementation for `applicationWillHide()`.
        public func applicationWillHide() {}
        /// Default no-op implementation for `applicationDidHide()`.
        public func applicationDidHide() {}
        /// Default no-op implementation for `applicationDidUnhide()`.
        public func applicationDidUnhide() {}
        /// Default no-op implementation for `applicationDidUpdate()`.
        public func applicationDidUpdate() {}
        /// Default no-op implementation for `applicationWillFinishLaunching()`.
        public func applicationWillFinishLaunching() {}
        /// Default no-op implementation for `applicationWillResignActive()`.
        public func applicationWillResignActive() {}
        /// Default no-op implementation for `applicationWillUnhide()`.
        public func applicationWillUnhide() {}
        /// Default no-op implementation for `applicationWillUpdate()`.
        public func applicationWillUpdate() {}
        /// Default no-op implementation for `applicationWillTerminate()`.
        public func applicationWillTerminate() {}
        /// Default no-op implementation for `applicationDidChangeScreenParameters()`.
        public func applicationDidChangeScreenParameters() {}
    }

    class MacOSLifecycleMonitor: PlatformPlugin {
        static var specificName = "Inferise_macOSLifecycleMonitor"
        let type = PluginType.utility
        let name = specificName
        weak var analytics: Analytics?

        private var application: NSApplication
        private var appNotifications: [NSNotification.Name] =
            [NSApplication.didFinishLaunchingNotification,
             NSApplication.didResignActiveNotification,
             NSApplication.willBecomeActiveNotification,
             NSApplication.didBecomeActiveNotification,
             NSApplication.didHideNotification,
             NSApplication.didUnhideNotification,
             NSApplication.didUpdateNotification,
             NSApplication.willHideNotification,
             NSApplication.willFinishLaunchingNotification,
             NSApplication.willResignActiveNotification,
             NSApplication.willUnhideNotification,
             NSApplication.willUpdateNotification,
             NSApplication.willTerminateNotification,
             NSApplication.didChangeScreenParametersNotification]

        required init() {
            self.application = NSApplication.shared
            self.setupListeners()
        }

        @objc
        func notificationResponse(notification: NSNotification) {
            switch notification.name {
            case NSApplication.didResignActiveNotification:
                self.didResignActive(notification: notification)
            case NSApplication.willBecomeActiveNotification:
                self.applicationWillBecomeActive(notification: notification)
            case NSApplication.didFinishLaunchingNotification:
                self.applicationDidFinishLaunching(notification: notification)
            case NSApplication.didBecomeActiveNotification:
                self.applicationDidBecomeActive(notification: notification)
            case NSApplication.didHideNotification:
                self.applicationDidHide(notification: notification)
            case NSApplication.didUnhideNotification:
                self.applicationDidUnhide(notification: notification)
            case NSApplication.didUpdateNotification:
                self.applicationDidUpdate(notification: notification)
            case NSApplication.willHideNotification:
                self.applicationWillHide(notification: notification)
            case NSApplication.willFinishLaunchingNotification:
                self.applicationWillFinishLaunching(notification: notification)
            case NSApplication.willResignActiveNotification:
                self.applicationWillResignActive(notification: notification)
            case NSApplication.willUnhideNotification:
                self.applicationWillUnhide(notification: notification)
            case NSApplication.willUpdateNotification:
                self.applicationWillUpdate(notification: notification)
            case NSApplication.willTerminateNotification:
                self.applicationWillTerminate(notification: notification)
            case NSApplication.didChangeScreenParametersNotification:
                self.applicationDidChangeScreenParameters(notification: notification)
            default:
                break
            }
        }

        func setupListeners() {
            // Configure the current life cycle events
            let notificationCenter = NotificationCenter.default
            for notification in self.appNotifications {
                notificationCenter.addObserver(self, selector: #selector(self.notificationResponse(notification:)), name: notification, object: self.application)
            }
        }

        func applicationWillBecomeActive(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillBecomeActive()
                }
            }
        }

        func applicationDidFinishLaunching(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    let options = notification.userInfo as? [String: Any]
                    validExt.application(didFinishLaunchingWithOptions: options)
                }
            }
        }

        func didResignActive(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidResignActive()
                }
            }
        }

        func applicationDidBecomeActive(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidBecomeActive()
                }
            }
        }

        func applicationDidHide(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidHide()
                }
            }
        }

        func applicationDidUnhide(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidUnhide()
                }
            }
        }

        func applicationDidUpdate(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidUpdate()
                }
            }
        }

        func applicationWillHide(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillHide()
                }
            }
        }

        func applicationWillFinishLaunching(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillFinishLaunching()
                }
            }
        }

        func applicationWillResignActive(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillResignActive()
                }
            }
        }

        func applicationWillUnhide(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillUnhide()
                }
            }
        }

        func applicationWillUpdate(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillUpdate()
                }
            }
        }

        func applicationWillTerminate(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationWillTerminate()
                }
            }
        }

        func applicationDidChangeScreenParameters(notification: NSNotification) {
            self.analytics?.apply { ext in
                if let validExt = ext as? macOSLifecycle {
                    validExt.applicationDidChangeScreenParameters()
                }
            }
        }
    }

    extension InferiseDestination: macOSLifecycle {
        public func applicationDidBecomeActive() {
            enterForeground()
        }

        public func applicationWillResignActive() {
            enterBackground()
        }
    }

    // MARK: - Interval Based Flush Policy Extension

    extension IntervalBasedFlushPolicy: macOSLifecycle {
        public func applicationWillEnterForeground() {
            enterForeground()
        }

        public func applicationDidEnterBackground() {
            enterBackground()
        }
    }

#endif
