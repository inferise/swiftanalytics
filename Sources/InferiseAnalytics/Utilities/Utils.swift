//
//  Utils.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 5/18/21.
//

import Foundation

#if os(Linux) || os(Windows)
    extension DispatchQueue {
        /// Enqueues a work item asynchronously and blocks until it finishes executing.
        func asyncAndWait(execute workItem: DispatchWorkItem) {
            async {
                workItem.perform()
            }
            workItem.wait()
        }
    }

    /// Linux doesn't have autoreleasepool.
    func autoreleasepool(closure: () -> Void) {
        closure()
    }
#endif

/// Inquire as to whether we are within a Unit Testing environment.
#if DEBUG
    var isUnitTesting: Bool = {
        // this will work on apple platforms, but fail on linux.
        if NSClassFromString("XCTestCase") != nil {
            return true
        }
        // this will work on linux and apple platforms, but not in anything with a UI
        // because XCTest doesn't come into the call stack till much later.
        let matches = Thread.callStackSymbols.filter { line in
            line.contains("XCTest") || line.contains("xctest")
        }
        if !matches.isEmpty {
            return true
        }
        // this will work on CircleCI to correctly detect test running.
        if ProcessInfo.processInfo.environment["CIRCLE_WORKFLOW_WORKSPACE_ID"] != nil {
            return true
        }
        // couldn't see anything that indicated we were testing.
        return false
    }()
#endif

/// Indicates whether the current process is running inside an app extension bundle.
var isAppExtension: Bool = {
    if Bundle.main.bundlePath.hasSuffix(".appex") {
        return true
    }
    return false
}()

/// Triggers an `assertionFailure` in `DEBUG` builds with the given diagnostic message.
func exceptionFailure(_ message: String) {
    #if DEBUG
        assertionFailure(message)
    #endif
}

/// Protocol enabling recursive unwrapping of nested optionals.
protocol Flattenable {
    /// Recursively unwraps nested optional layers into the innermost non-nil value, or `nil`.
    func flattened() -> Any?
}

extension Optional: Flattenable {
    func flattened() -> Any? {
        switch self {
        case .some(let nested as Flattenable): nested.flattened()
        case .some(let value): value
        case .none: nil
        }
    }
}

/// Returns (and creates if needed) the persistent event storage directory for the given write key.
func eventStorageDirectory(writeKey: String) -> URL {
    #if os(tvOS)
        // tvOS does not allow creation of Application Support on physical devices (EPERM).
        // Caches is the only reliably writable location; it may be purged under storage
        // pressure, but events only need to survive long enough to flush.
        let baseURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    #else
        let baseURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    #endif
    let ingestURL = baseURL.appendingPathComponent("inferise/\(writeKey)/")

    // Handle one-time migration from old locations
    migrateFromOldLocations(writeKey: writeKey, to: ingestURL)

    // try to create it, will fail if already exists, nbd.
    // tvOS, watchOS regularly clear out data.
    do {
        try FileManager.default.createDirectory(at: ingestURL, withIntermediateDirectories: true, attributes: nil)
    } catch {
        Analytics.inferiseLog(message: "Failed to create storage directory \(ingestURL): \(error)", kind: .error)
    }
    return ingestURL
}

private func migrateFromOldLocations(writeKey: String, to newLocation: URL) {
    let fm = FileManager.default

    // Derive the new storage dir from the URL we were given, so it stays
    // consistent with whatever directory eventStorageDirectory() chose.
    // newLocation is …/inferise/<writeKey>/, so dropping the writeKey gives us …/inferise/.
    let newStorageDir = newLocation.deletingLastPathComponent()

    // If the storage dir already exists in app support, we're done
    guard !fm.fileExists(atPath: newStorageDir.path) else { return }

    // Only check the old location that was actually used on this platform
    #if (os(iOS) || os(watchOS)) && !targetEnvironment(macCatalyst)
        let oldSearchPath = FileManager.SearchPathDirectory.documentDirectory
    #else
        let oldSearchPath = FileManager.SearchPathDirectory.cachesDirectory
    #endif

    guard let oldBaseURL = fm.urls(for: oldSearchPath, in: .userDomainMask).first else { return }
    let oldStorageDir = oldBaseURL.appendingPathComponent("inferise")

    guard fm.fileExists(atPath: oldStorageDir.path) else { return }

    do {
        try fm.moveItem(at: oldStorageDir, to: newStorageDir)
        Analytics.inferiseLog(message: "Migrated analytics data from \(oldStorageDir.path)", kind: .debug)
    } catch {
        Analytics.inferiseLog(message: "Failed to migrate from \(oldStorageDir.path): \(error)", kind: .error)
    }
}
