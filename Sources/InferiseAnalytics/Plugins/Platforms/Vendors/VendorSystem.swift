//
//  VendorSystem.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 2/26/21.
//

import Foundation

/// Screen dimensions in points or platform-native screen units.
struct ScreenSize {
    /// Horizontal screen dimension.
    let width: Double
    /// Vertical screen dimension.
    let height: Double
}

/// Network transport type for an active connection.
enum ConnectionType {
    /// Cellular wireless network connection.
    case cellular
    /// Wi-Fi network connection.
    case wifi
    /// Bluetooth network connection.
    case bluetooth
}

/// Current network reachability status of the device.
enum ConnectionStatus {
    /// Device has no active network connection.
    case offline
    /// Device is connected over the associated network transport.
    case online(ConnectionType)
    /// Network reachability could not be determined.
    case unknown
}

/// Base class providing platform-specific hardware, OS, and connectivity metadata.
class VendorSystem {
    /// Hardware manufacturer name.
    var manufacturer: String {
        "unknown"
    }

    /// Platform identifier string (for example, `"ios"` or `"macos"`).
    var type: String {
        "unknown"
    }

    /// Hardware model identifier.
    var model: String {
        "unknown"
    }

    /// Human-readable device name or model category.
    var name: String {
        "unknown"
    }

    /// Vendor-scoped device identifier, when supported by the platform.
    var identifierForVendor: String? {
        nil
    }

    /// Operating system name.
    var systemName: String {
        "unknown"
    }

    /// Operating system version string.
    var systemVersion: String {
        ""
    }

    /// Primary screen dimensions.
    var screenSize: ScreenSize {
        ScreenSize(width: 0, height: 0)
    }

    /// Default HTTP user-agent string for the platform, if available.
    var userAgent: String? {
        "unknown"
    }

    /// Current network connection status.
    var connection: ConnectionStatus {
        ConnectionStatus.unknown
    }

    /// Platform-specific plugins automatically registered for this OS.
    var requiredPlugins: [PlatformPlugin] {
        []
    }

    /// Shared `VendorSystem` instance for the current compilation platform.
    static var current: VendorSystem = {
        #if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
            return IOSVendorSystem()
        #elseif os(macOS)
            return MacOSVendorSystem()
        #elseif os(watchOS)
            return WatchOSVendorSystem()
        #elseif os(Linux)
            return LinuxVendorSystem()
        #else
            return VendorSystem()
        #endif
    }()
}
