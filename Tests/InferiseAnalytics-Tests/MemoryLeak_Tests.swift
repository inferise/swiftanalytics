//
//  MemoryLeak_Tests.swift
//
//
//  Created by Brandon Sneed on 10/17/22.
//

import XCTest
@testable import InferiseAnalytics

final class MemoryLeakTests: XCTestCase {
    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    private func collectPlatformPlugins(from analytics: Analytics) throws -> [Plugin] {
        var plugins = [Plugin]()
        #if !os(Linux) && !os(Windows)
            try plugins.append(XCTUnwrap(analytics.find(pluginType: DeviceToken.self)))
        #endif
        #if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
            try plugins.append(XCTUnwrap(analytics.find(pluginType: IOSLifecycleEvents.self)))
            try plugins.append(XCTUnwrap(analytics.find(pluginType: IOSLifecycleMonitor.self)))
        #elseif os(watchOS)
            try plugins.append(XCTUnwrap(analytics.find(pluginType: WatchOSLifecycleEvents.self)))
            try plugins.append(XCTUnwrap(analytics.find(pluginType: WatchOSLifecycleMonitor.self)))
        #elseif os(macOS)
            try plugins.append(XCTUnwrap(analytics.find(pluginType: MacOSLifecycleEvents.self)))
            try plugins.append(XCTUnwrap(analytics.find(pluginType: MacOSLifecycleMonitor.self)))
        #endif
        return plugins
    }

    func testLeaksVerbose() throws {
        let analytics = Analytics(
            configuration: Configuration(writeKey: uniqueWriteKey())
                .flushInterval(9999)
                .flushAt(9999)
                .blockNetworkEgress()
        )

        waitUntilStarted(analytics: analytics)
        analytics.track(name: "test")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        let inferiseDest = try XCTUnwrap(analytics.find(pluginType: InferiseDestination.self))
        let destMetadata = try XCTUnwrap(inferiseDest.timeline.find(pluginType: DestinationMetadataPlugin.self))
        let startupQueue = try XCTUnwrap(analytics.find(pluginType: StartupQueue.self))
        let context = try XCTUnwrap(analytics.find(pluginType: Context.self))
        let platformPlugins = try self.collectPlatformPlugins(from: analytics)

        // test that enrichment closure isn't leaked.  was previously a retain loop.
        analytics.add { event in
            event
        }

        analytics.remove(plugin: startupQueue)
        analytics.remove(plugin: inferiseDest)
        inferiseDest.remove(plugin: destMetadata)
        analytics.remove(plugin: context)
        for plugin in platformPlugins {
            analytics.remove(plugin: plugin)
        }

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        checkIfLeaked(inferiseDest)
        checkIfLeaked(destMetadata)
        checkIfLeaked(startupQueue)
        checkIfLeaked(context)
        for plugin in platformPlugins {
            checkIfLeaked(plugin)
        }
        checkIfLeaked(analytics)
    }

    func testLeaksSimple() {
        let analytics = Analytics(
            configuration: Configuration(writeKey: uniqueWriteKey())
                .flushInterval(9999)
                .flushAt(9999)
                .blockNetworkEgress()
        )

        waitUntilStarted(analytics: analytics)
        analytics.track(name: "test")

        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        checkIfLeaked(analytics)
    }
}
