//
//  AppleUtils.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 2/26/21.
//

import Foundation

// MARK: - iOS, tvOS, visionOS, Catalyst

#if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)

    import SystemConfiguration
    import UIKit

    class IOSVendorSystem: VendorSystem {
        private let device = UIDevice.current

        override var manufacturer: String {
            "Apple"
        }

        override var type: String {
            #if os(iOS)
                return "ios"
            #elseif os(tvOS)
                return "tvos"
            #elseif os(visionOS)
                return "visionos"
            #elseif targetEnvironment(macCatalyst)
                return "macos"
            #else
                return "unknown"
            #endif
        }

        override var model: String {
            // eg. "iPhone5,1"
            self.deviceModel()
        }

        override var name: String {
            // eg. "iPod Touch"
            self.device.model
        }

        override var identifierForVendor: String? {
            self.device.identifierForVendor?.uuidString
        }

        override var systemName: String {
            self.device.systemName
        }

        override var systemVersion: String {
            self.device.systemVersion
        }

        override var screenSize: ScreenSize {
            #if os(iOS) || os(tvOS)
                let screenSize = UIScreen.main.bounds.size
                return ScreenSize(width: Double(screenSize.width), height: Double(screenSize.height))
            #elseif os(visionOS)
                let windowSize = UIApplication.shared.delegate?.window??.bounds.size
                return windowSize.map { ScreenSize(width: $0.width, height: $0.height) } ?? ScreenSize(width: 1280, height: 720)
            #endif
        }

        override var userAgent: String? {
            UserAgent.value
        }

        override var connection: ConnectionStatus {
            connectionStatus()
        }

        override var requiredPlugins: [PlatformPlugin] {
            [IOSLifecycleMonitor(), DeviceToken()]
        }

        private func deviceModel() -> String {
            var systemInfo = utsname()
            uname(&systemInfo)
            let machineMirror = Mirror(reflecting: systemInfo.machine)
            let identifier = machineMirror.children.reduce(into: "") { identifier, element in
                guard let value = element.value as? Int8, value != 0 else { return }
                identifier += String(UnicodeScalar(UInt8(value)))
            }
            return identifier
        }
    }

#endif

// MARK: - watchOS

#if os(watchOS)

    import WatchKit
    import Network

    class WatchOSVendorSystem: VendorSystem {
        private let device = WKInterfaceDevice.current()

        override var manufacturer: String {
            "Apple"
        }

        override var type: String {
            "watchos"
        }

        override var model: String {
            self.deviceModel()
        }

        override var name: String {
            self.device.model
        }

        override var identifierForVendor: String? {
            self.device.identifierForVendor?.uuidString
        }

        override var systemName: String {
            self.device.systemName
        }

        override var systemVersion: String {
            self.device.systemVersion
        }

        override var screenSize: ScreenSize {
            let screenSize = self.device.screenBounds.size
            return ScreenSize(width: Double(screenSize.width), height: Double(screenSize.height))
        }

        override var userAgent: String? {
            UserAgent.value
        }

        override var connection: ConnectionStatus {
            let path = NWPathMonitor().currentPath
            let interfaces = path.availableInterfaces

            var cellular = false
            var wifi = false
            for interface in interfaces {
                if interface.type == .cellular {
                    cellular = true
                } else if interface.type == .wifi {
                    wifi = true
                }
            }
            if cellular {
                return ConnectionStatus.online(.cellular)
            } else if wifi {
                return ConnectionStatus.online(.wifi)
            }
            return ConnectionStatus.unknown
        }

        override var requiredPlugins: [PlatformPlugin] {
            [WatchOSLifecycleMonitor(), DeviceToken()]
        }

        private func deviceModel() -> String {
            var name: [Int32] = [CTL_HW, HW_MACHINE]
            var size: Int = 2
            sysctl(&name, 2, nil, &size, nil, 0)
            var hwMachine = [CChar](repeating: 0, count: Int(size))
            sysctl(&name, 2, &hwMachine, &size, nil, 0)
            let model = String(cString: hwMachine)
            return model
        }
    }

#endif

// MARK: - macOS

#if os(macOS)

    import Cocoa
    import WebKit

    class MacOSVendorSystem: VendorSystem {
        private let device = ProcessInfo.processInfo

        override var manufacturer: String {
            "Apple"
        }

        override var type: String {
            "macos"
        }

        override var model: String {
            self.deviceModel()
        }

        override var identifierForVendor: String? {
            // apple suggested to use this for receipt validation
            // in MAS, works for this too.
            self.macAddress(bsd: "en0")
        }

        override var systemName: String {
            "macOS"
        }

        override var systemVersion: String {
            String(
                format: "%ld.%ld.%ld",
                self.device.operatingSystemVersion.majorVersion,
                self.device.operatingSystemVersion.minorVersion,
                self.device.operatingSystemVersion.patchVersion
            )
        }

        override var screenSize: ScreenSize {
            let screenSize = NSScreen.main?.frame.size ?? CGSize(width: 0, height: 0)
            return ScreenSize(width: Double(screenSize.width), height: Double(screenSize.height))
        }

        override var userAgent: String? {
            UserAgent.value
        }

        override var connection: ConnectionStatus {
            connectionStatus()
        }

        override var requiredPlugins: [PlatformPlugin] {
            [MacOSLifecycleMonitor(), DeviceToken()]
        }

        private func deviceModel() -> String {
            var systemInfo = utsname()
            uname(&systemInfo)
            let machineMirror = Mirror(reflecting: systemInfo.machine)
            let identifier = machineMirror.children.reduce(into: "") { identifier, element in
                guard let value = element.value as? Int8, value != 0 else { return }
                identifier += String(UnicodeScalar(UInt8(value)))
            }
            return identifier
        }

        private func macAddress(bsd: String) -> String? {
            let macAddressLength = 6
            let separator = ":"

            var length: size_t = 0
            var buffer: [CChar]

            let bsdIndex = Int32(if_nametoindex(bsd))
            if bsdIndex == 0 {
                return nil
            }
            let bsdData = Data(bsd.utf8)
            var managementInfoBase = [CTL_NET, AF_ROUTE, 0, AF_LINK, NET_RT_IFLIST, bsdIndex]

            if sysctl(&managementInfoBase, 6, nil, &length, nil, 0) < 0 {
                return nil
            }

            buffer = [CChar](unsafeUninitializedCapacity: length, initializingWith: { buffer, initializedCount in
                for index in 0..<length {
                    buffer[index] = 0
                }
                initializedCount = length
            })

            if sysctl(&managementInfoBase, 6, &buffer, &length, nil, 0) < 0 {
                return nil
            }

            let infoData = Data(bytes: buffer, count: length)
            let indexAfterMsghdr = MemoryLayout<if_msghdr>.stride + 1
            guard indexAfterMsghdr < infoData.endIndex,
                  let rangeOfToken = infoData[indexAfterMsghdr...].range(of: bsdData) else {
                return nil
            }
            let lower = rangeOfToken.upperBound
            let upper = lower + macAddressLength
            guard upper <= infoData.endIndex else {
                return nil
            }
            let macAddressData = infoData[lower..<upper]
            let addressBytes = macAddressData.map { String(format: "%02x", $0) }
            return addressBytes.joined(separator: separator)
        }
    }

#endif

// MARK: - Reachability

#if os(iOS) || os(tvOS) || os(visionOS) || os(macOS) || targetEnvironment(macCatalyst)

    #if os(macOS)
        import SystemConfiguration
    #endif

    extension ConnectionStatus {
        /// Creates a connection status from SystemConfiguration reachability flags.
        /// - Parameter flags: Network reachability flags returned by `SCNetworkReachability`.
        init(reachabilityFlags flags: SCNetworkReachabilityFlags) {
            let connectionRequired = flags.contains(.connectionRequired)
            let isReachable = flags.contains(.reachable)
            #if !os(macOS)
                let isCellular = flags.contains(.isWWAN)
            #endif

            if !connectionRequired && isReachable {
                #if !os(macOS)
                    if isCellular {
                        self = .online(.cellular)
                    } else {
                        self = .online(.wifi)
                    }
                #else
                    self = .online(.wifi)
                #endif
            } else {
                self = .offline
            }
        }
    }

    // MARK: - - Connection Status stuff

    /// Periodically polls system network reachability and caches the latest connection status.
    class ConnectionMonitor {
        private var timer: QueueTimer?

        /// Shared singleton connection monitor instance.
        static let shared = ConnectionMonitor()

        /// Most recently observed network connection status.
        @Atomic var connectionStatus: ConnectionStatus = .unknown

        /// Starts a repeating timer to refresh network reachability every five minutes.
        init() {
            self.timer = QueueTimer(interval: 300, immediate: true) { [weak self] in
                guard let self else { return }
                self.check()
            }
        }

        /// Queries current network reachability flags and updates `connectionStatus`.
        func check() {
            var zeroAddress = sockaddr_in()
            zeroAddress.sin_len = UInt8(MemoryLayout.size(ofValue: zeroAddress))
            zeroAddress.sin_family = sa_family_t(AF_INET)

            guard let defaultRouteReachability = (withUnsafePointer(to: &zeroAddress) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { zeroSockAddress in
                    SCNetworkReachabilityCreateWithAddress(nil, zeroSockAddress)
                }
            }) else {
                _connectionStatus.set(.unknown)
                return
            }

            var flags: SCNetworkReachabilityFlags = []
            if !SCNetworkReachabilityGetFlags(defaultRouteReachability, &flags) {
                _connectionStatus.set(.unknown)
                return
            }

            _connectionStatus.set(ConnectionStatus(reachabilityFlags: flags))
        }
    }

    /// Returns the cached network connection status from `ConnectionMonitor.shared`.
    func connectionStatus() -> ConnectionStatus {
        ConnectionMonitor.shared.connectionStatus
    }

    /*
     /* 5-minute timer to check connection status.  Checking this for
      every event that comes through seems like overkill. */

     private var __inferise_connectionStatus: ConnectionStatus = .unknown
     private var __inferise_connectionStatusTimer: QueueTimer? = nil
     private var __inferise_connectionStatusLock = NSLock()

     internal func __inferise_connectionStatusCheck() -> ConnectionStatus {
         var zeroAddress = sockaddr_in()
         zeroAddress.sin_len = UInt8(MemoryLayout.size(ofValue: zeroAddress))
         zeroAddress.sin_family = sa_family_t(AF_INET)

         guard let defaultRouteReachability = (withUnsafePointer(to: &zeroAddress) {
             $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { zeroSockAddress in
                 SCNetworkReachabilityCreateWithAddress(nil, zeroSockAddress)
             }
         }) else {
            return .unknown
         }

         var flags : SCNetworkReachabilityFlags = []
         if !SCNetworkReachabilityGetFlags(defaultRouteReachability, &flags) {
             return .unknown
         }

         return ConnectionStatus(reachabilityFlags: flags)
     }

     internal func connectionStatus() -> ConnectionStatus {
         // the locking may seem like overkill since we're updating it in a queue
         // however, it is necessary since we're polling. :(
         if __inferise_connectionStatusTimer == nil {
             __inferise_connectionStatusTimer = QueueTimer(interval: 300, immediate: true) {
                 __inferise_connectionStatusLock.lock()
                 defer { __inferise_connectionStatusLock.unlock() }
                 __inferise_connectionStatus = __inferise_connectionStatusCheck()
             }
         }

         __inferise_connectionStatusLock.lock()
         defer { __inferise_connectionStatusLock.unlock() }
         return __inferise_connectionStatus
     }
     */
#endif
