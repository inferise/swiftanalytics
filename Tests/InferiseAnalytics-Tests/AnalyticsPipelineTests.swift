//
//  AnalyticsPipelineTests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

/// Unit tests covering AnalyticsPipelineTests.
final class AnalyticsPipelineTests: XCTestCase {
    private class AnyDestination: DestinationPlugin {
        var timeline: Timeline
        let type: PluginType
        let key: String
        weak var analytics: Analytics?

        init(key: String) {
            self.key = key
            self.type = .destination
            self.timeline = Timeline()
        }
    }

    /// Test to ensure bundled and unbundled integrations are populated correctly.
    func testDestinationMetadata() throws {
        let writeKey = uniqueWriteKey()
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())
        let mixpanel = AnyDestination(key: "Mixpanel")
        let outputReader = OutputReaderPlugin()

        // we want the output reader on the Inferise destination
        // cuz that's the only place the metadata is getting added.
        let inferiseDest = analytics.find(pluginType: InferiseDestination.self)
        inferiseDest?.add(plugin: outputReader)

        analytics.add(plugin: mixpanel)
        var settings = Settings(writeKey: writeKey)
        let integrations = try JSON([
            InferiseDestination.Constants.integrationName.rawValue: JSON([
                "unbundledIntegrations":
                    [
                        "Customer.io",
                        "Mixpanel",
                        "Amplitude",
                    ],
            ]),
            "Mixpanel": JSON(["someKey": "someVal"]),
        ])
        settings.integrations = integrations
        analytics.store.dispatch(action: System.UpdateSettingsAction(settings: settings))

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "sampleEvent")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let metadata = trackEvent?._metadata

        XCTAssertEqual(metadata?.bundled, ["Mixpanel"])
        XCTAssertEqual(metadata?.unbundled.sorted(), ["Amplitude", "Customer.io"])
    }

    /// Test to ensure bundled and active integrations are populated correctly
    func testDestinationMetadataUnbundled() throws {
        let writeKey = uniqueWriteKey()
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())
        let mixpanel = AnyDestination(key: "Mixpanel")
        let outputReader = OutputReaderPlugin()

        // we want the output reader on the Inferise destination
        // cuz that's the only place the metadata is getting added.
        let inferiseDest = analytics.find(pluginType: InferiseDestination.self)
        inferiseDest?.add(plugin: outputReader)

        analytics.add(plugin: mixpanel)
        var settings = Settings(writeKey: writeKey)
        let integrations = try JSON([
            InferiseDestination.Constants.integrationName.rawValue: JSON([
                "unbundledIntegrations":
                    [
                        "Customer.io",
                    ],
            ]),
            "Mixpanel": JSON(["someKey": "someVal"]),
            "Amplitude": JSON(["someKey": "somVal"]),
            "dest1": JSON(["someKey": "someVal"]),
        ])
        settings.integrations = integrations
        analytics.store.dispatch(action: System.UpdateSettingsAction(settings: settings))

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "sampleEvent")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let metadata = trackEvent?._metadata

        XCTAssertEqual(metadata?.bundled, ["Mixpanel"])
        XCTAssertEqual(metadata?.unbundled.sorted(), ["Amplitude", "Customer.io", "dest1"])
    }

    func testRequestFactory() {
        let factoryHit = XCTestExpectation(description: "requestFactory invoked")
        let config = Configuration(writeKey: "testSequential").blockNetworkEgress().requestFactory { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Encoding"), "gzip")
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8"
            )
            XCTAssertTrue(
                request.value(forHTTPHeaderField: "User-Agent")?.contains("inferise-swift/") == true
            )
            factoryHit.fulfill()
            return request
        }.failNetworkEgress()
            .errorHandler { error in
                switch error {
                case AnalyticsError.networkServerRejected:
                    // expected: the stubbed session rejects the batch upload
                    break
                case AnalyticsError.settingsFail:
                    // expected: that same stub has no settings body to return
                    break
                default:
                    XCTFail("\(error)")
                }
            }
        let analytics = Analytics(configuration: config)
        analytics.storage.hardReset(doYouKnowHowToUseThis: true)
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "something")

        let flushDone = XCTestExpectation(description: "flush completed")
        analytics.flush {
            flushDone.fulfill()
        }

        wait(for: [factoryHit, flushDone], timeout: 5.0)
    }

    func testEnrichment() {
        let sourceHitExpectation = XCTestExpectation(description: "source enrichment applied")
        let sourceEnrichment: EnrichmentClosure = { event in
            sourceHitExpectation.fulfill()
            return event
        }

        let destHitExpectation = XCTestExpectation(description: "destination enrichment applied")
        let destEnrichment: EnrichmentClosure = { event in
            destHitExpectation.fulfill()
            return event
        }

        let config = Configuration(writeKey: "testEnrichments")
            .blockNetworkEgress()
        let analytics = Analytics(configuration: config)
        analytics.storage.hardReset(doYouKnowHowToUseThis: true)
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        analytics.add(enrichment: sourceEnrichment)

        let destination = analytics.find(pluginType: InferiseDestination.self)
        destination?.add(enrichment: destEnrichment)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "something")

        let flushDone = XCTestExpectation(description: "flush completed")
        analytics.flush {
            flushDone.fulfill()
        }

        wait(for: [sourceHitExpectation, destHitExpectation, flushDone], timeout: 5.0)
    }

    func testSharedInstance() {
        Analytics.firstInstance = nil

        let dead = Analytics.shared()
        XCTAssertTrue(dead.isDead)

        let alive = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        XCTAssertFalse(alive.isDead)

        let shared = Analytics.shared()
        XCTAssertFalse(shared.isDead)

        XCTAssertTrue(alive === shared)

        let alive2 = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let shared2 = Analytics.shared()
        XCTAssertFalse(alive2 === shared2)
        XCTAssertTrue(shared2 === shared)
    }

    func testAsyncOperatingMode() {
        // Use a specific writekey to this test so we do not collide with other cached items.
        let analytics = Analytics(
            configuration: Configuration(writeKey: "testFlush_asyncMode")
                .flushInterval(9999)
                .flushAt(9999)
                .operatingMode(.asynchronous)
                .blockNetworkEgress()
        )

        waitUntilStarted(analytics: analytics)

        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        let expectation = XCTestExpectation()

        // put an event in the pipe ...
        analytics.track(name: "completion test1")

        RunLoop.main.run(until: .distantPast)

        // flush it, that'll get us an upload going
        analytics.flush {
            // verify completion is called.
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: .infinity)

        XCTAssertNil(analytics.pendingUploads)
    }

    func testSyncOperatingMode() {
        // Use a specific writekey to this test so we do not collide with other cached items.
        let analytics = Analytics(
            configuration: Configuration(writeKey: "testFlush_syncMode")
                .flushInterval(9999)
                .flushAt(9999)
                .operatingMode(.synchronous)
                .blockNetworkEgress()
        )

        waitUntilStarted(analytics: analytics)

        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        let expectation = XCTestExpectation()
        // put an event in the pipe ...
        analytics.track(name: "completion test1")
        // flush it, that'll get us an upload going
        analytics.flush {
            // verify completion is called.
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: .infinity)

        XCTAssertNil(analytics.pendingUploads)

        // put another event in the pipe.
        analytics.track(name: "completion test2")
        analytics.flush()

        // flush shouldn't return until all uploads are done, cuz
        // it's running in sync mode.
        XCTAssertNil(analytics.pendingUploads)
    }

    func testFindAll() {
        let analytics = Analytics(
            configuration: Configuration(writeKey: "testFindAll")
                .flushInterval(9999)
                .flushAt(9999)
                .operatingMode(.synchronous)
                .blockNetworkEgress()
        )

        analytics.add(plugin: ZiggyPlugin())
        analytics.add(plugin: ZiggyPlugin())
        analytics.add(plugin: ZiggyPlugin())

        let myDestination = MyDestination()
        myDestination.add(plugin: GooberPlugin())
        myDestination.add(plugin: GooberPlugin())

        analytics.add(plugin: myDestination)

        waitUntilStarted(analytics: analytics)

        let ziggysFound = analytics.findAll(pluginType: ZiggyPlugin.self)
        let goobersFound = myDestination.findAll(pluginType: GooberPlugin.self)

        XCTAssertEqual(ziggysFound?.count, 3)
        XCTAssertEqual(goobersFound?.count, 2)
    }

    func testJSONNaNDefaultHandlingZero() {
        // notice we didn't set the nan handling option.  zero is the default.
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "test track", properties: ["TestNaN": Double.nan])

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(trackEvent?.event == "test track")
        XCTAssertTrue(trackEvent?.type == "track")
        let value: Double? = trackEvent?.properties?.value(forKeyPath: "TestNaN")
        XCTAssertTrue(value == 0)
    }

    func testJSONNaNHandlingNull() {
        let analytics = Analytics(
            configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress()
                .jsonNonConformingNumberStrategy(.null)
        )
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "test track", properties: ["TestNaN": Double.nan])

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(trackEvent?.event == "test track")
        XCTAssertTrue(trackEvent?.type == "track")
        let value: Double? = trackEvent?.properties?.value(forKeyPath: "TestNaN")
        XCTAssertNil(value)
    }

    // Linux doesn't know what URLProtocol is and on watchOS it somehow works differently and isn't hit.
    #if !os(Linux) && !os(watchOS) && !os(Windows)
        func testFailedUploadResponse() throws {
            // register our network blocker (returns 400 response)
            guard URLProtocol.registerClass(FailedNetworkCalls.self) else {
                XCTFail("Failed to register FailedNetworkCalls as a URLProtocol")
                return
            }

            let analytics = Analytics(configuration: Configuration(writeKey: "networkTest").blockNetworkEgress())

            waitUntilStarted(analytics: analytics)

            // set the httpClient to use our blocker session
            let destination = analytics.find(pluginType: InferiseDestination.self)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.allowsCellularAccess = true
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForRequest = 60
            configuration.httpMaximumConnectionsPerHost = 2
            configuration.protocolClasses = [FailedNetworkCalls.self]
            configuration.httpAdditionalHeaders = [
                "Content-Type": "application/json; charset=utf-8",
                "Authorization": "Basic test",
                "User-Agent": "analytics-ios/\(Analytics.version())",
            ]

            let blockSession = URLSession(
                configuration: configuration, delegate: nil, delegateQueue: nil
            )

            destination?.httpClient?.session = blockSession

            analytics.track(name: "test track", properties: ["Malformed Paylod": "My Failed Prop"])

            // get fileUrl from track call
            let storedEvents = analytics.storage.read(.events)
            let fileURL = try XCTUnwrap(storedEvents?.dataFiles?[0])

            let expectation = XCTestExpectation()

            analytics.flush {
                expectation.fulfill()
            }

            wait(for: [expectation], timeout: .infinity)

            let newStoredEvents: [URL]? = analytics.storage.read(.events)

            XCTAssertNil(newStoredEvents)

            XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        }
    #endif
}
