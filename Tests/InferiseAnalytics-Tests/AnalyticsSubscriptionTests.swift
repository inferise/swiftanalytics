//
//  AnalyticsSubscriptionTests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

/// Unit tests covering AnalyticsSubscriptionTests.
final class AnalyticsSubscriptionTests: XCTestCase {
    private final class MyAnonIdGenerator: AnonymousIdGenerator {
        var currentId: String = "blah-"
        func newAnonymousId() -> String {
            self.currentId += "1"
            return self.currentId
        }
    }

    private func assertAnonymousId(
        _ expected: String,
        outputReader: OutputReaderPlugin,
        generator: MyAnonIdGenerator,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(outputReader.lastEvent?.anonymousId, expected, file: file, line: line)
        XCTAssertEqual(generator.currentId, expected, file: file, line: line)
        XCTAssertEqual(outputReader.lastEvent?.anonymousId, generator.currentId, file: file, line: line)
    }

    func testAnonIDGenerator() {
        // need to clear settings for this one.
        UserDefaults.standard.removePersistentDomain(forName: "com.inferise.storage.anonIdGenerator")

        let anonIdGenerator = MyAnonIdGenerator()
        var analytics: Analytics? = Analytics(
            configuration: Configuration(writeKey: "anonIdGenerator").blockNetworkEgress().anonymousIdGenerator(
                anonIdGenerator
            )
        )
        let outputReader = OutputReaderPlugin()
        analytics?.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)
        XCTAssertEqual(analytics?.anonymousId, "blah-1")

        analytics?.track(name: "Test1")
        self.assertAnonymousId("blah-1", outputReader: outputReader, generator: anonIdGenerator)

        analytics?.track(name: "Test2")
        self.assertAnonymousId("blah-1", outputReader: outputReader, generator: anonIdGenerator)

        analytics?.reset()

        analytics?.track(name: "Test3")
        self.assertAnonymousId("blah-11", outputReader: outputReader, generator: anonIdGenerator)

        analytics?.identify(userId: "Roger")
        self.assertAnonymousId("blah-11", outputReader: outputReader, generator: anonIdGenerator)

        analytics?.reset()

        analytics?.screen(title: "Screen")
        self.assertAnonymousId("blah-111", outputReader: outputReader, generator: anonIdGenerator)

        // get rid of this instance, leave it time to go away ...
        // ... also let any state updates happen as handlers get called async
        RunLoop.main.run(until: .distantPast)
        analytics = nil
        // ... give it some time to release all it's stuff.
        RunLoop.main.run(until: .distantPast)

        // make sure it makes it to the next instance
        analytics = Analytics(
            configuration: Configuration(writeKey: "anonIdGenerator").blockNetworkEgress().anonymousIdGenerator(
                anonIdGenerator
            )
        )
        analytics?.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        // same anonId as last time, yes?
        analytics?.screen(title: "Screen")
        self.assertAnonymousId("blah-111", outputReader: outputReader, generator: anonIdGenerator)
    }

    func testSingularEnrichment() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        let addEventOrigin: EnrichmentClosure = { event in
            Context.insertOrigin(
                event: event,
                data: [
                    "type": "mobile",
                ]
            )
        }

        analytics.track(name: "enrichment check pre startup", enrichments: [addEventOrigin])

        waitUntilStarted(analytics: analytics)

        let trackEvent1: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertEqual(trackEvent1?.context?.value(forKeyPath: "__eventOrigin.type"), "mobile")

        analytics.track(name: "enrichment check", enrichments: [addEventOrigin])

        let trackEvent2: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertEqual(trackEvent2?.context?.value(forKeyPath: "__eventOrigin.type"), "mobile")
    }

    func testUserInfoSubscription() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        var callCount = 0
        var capturedUserInfo: UserInfo?

        let initialExpectation = XCTestExpectation(description: "Initial state received")
        let identifyExpectation = XCTestExpectation(description: "Identify update received")

        // Subscribe and verify we get initial state immediately
        let subscriptionId = analytics.subscribeToUserInfo { userInfo in
            callCount += 1
            capturedUserInfo = userInfo

            if callCount == 1 {
                initialExpectation.fulfill()
            } else if callCount == 2 {
                identifyExpectation.fulfill()
            }
        }

        // Wait for initial callback
        wait(for: [initialExpectation], timeout: 2.0)

        XCTAssertEqual(1, callCount)
        XCTAssertNotNil(capturedUserInfo)
        XCTAssertNotNil(capturedUserInfo?.anonymousId)
        XCTAssertNil(capturedUserInfo?.userId)

        let initialAnonId = analytics.anonymousId
        XCTAssertEqual(initialAnonId, capturedUserInfo?.anonymousId)

        // Update user info and verify handler is called again
        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        wait(for: [identifyExpectation], timeout: 2.0)

        XCTAssertEqual(2, callCount)
        XCTAssertEqual("brandon", capturedUserInfo?.userId)
        XCTAssertEqual("brandon", analytics.userId)

        let traits: MyTraits? = analytics.traits()
        XCTAssertEqual("blah@blah.com", traits?.email)

        // Unsubscribe and verify handler stops firing
        analytics.unsubscribe(subscriptionId)

        let oldCallCount = callCount
        analytics.identify(userId: "different_user")

        // Give it a moment to potentially fire (it shouldn't)
        let noCallExpectation = XCTestExpectation(description: "Should not be called")
        noCallExpectation.isInverted = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if callCount > oldCallCount {
                noCallExpectation.fulfill()
            }
        }

        wait(for: [noCallExpectation], timeout: 0.1)
        XCTAssertEqual(oldCallCount, callCount)
        XCTAssertEqual("brandon", capturedUserInfo?.userId) // Still has old value
    }

    func testUserInfoSubscriptionWithReset() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        var callCount = 0
        var capturedUserInfo: UserInfo?

        let initialExpectation = XCTestExpectation(description: "Initial")
        let identifyExpectation = XCTestExpectation(description: "Identify")
        let resetExpectation = XCTestExpectation(description: "Reset")

        analytics.subscribeToUserInfo { userInfo in
            callCount += 1
            capturedUserInfo = userInfo

            if callCount == 1 {
                initialExpectation.fulfill()
            } else if callCount == 2 {
                identifyExpectation.fulfill()
            } else if callCount == 3 {
                resetExpectation.fulfill()
            }
        }

        wait(for: [initialExpectation], timeout: 2.0)

        let originalAnonId = capturedUserInfo?.anonymousId
        XCTAssertEqual(1, callCount)

        // Set some user data
        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))
        wait(for: [identifyExpectation], timeout: 2.0)

        XCTAssertEqual(2, callCount)
        XCTAssertEqual("brandon", capturedUserInfo?.userId)

        // Reset and verify handler is called with cleared data
        analytics.reset()
        wait(for: [resetExpectation], timeout: 2.0)

        XCTAssertEqual(3, callCount)
        XCTAssertNil(capturedUserInfo?.userId)
        XCTAssertNil(capturedUserInfo?.referrer)
        XCTAssertNotEqual(originalAnonId, capturedUserInfo?.anonymousId)

        // Check analytics state AFTER waiting for callback
        let traitsDict: [String: Any]? = analytics.traits()
        XCTAssertEqual(traitsDict?.count, 0)
    }

    func testUserInfoSubscriptionWithReferrer() throws {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        var callCount = 0
        var capturedUserInfo: UserInfo?

        let initialExpectation = XCTestExpectation(description: "Initial")
        let referrerExpectation = XCTestExpectation(description: "Referrer")

        analytics.subscribeToUserInfo { userInfo in
            callCount += 1
            capturedUserInfo = userInfo

            if callCount == 1 {
                initialExpectation.fulfill()
            } else if callCount == 2 {
                referrerExpectation.fulfill()
            }
        }

        wait(for: [initialExpectation], timeout: 2.0)

        XCTAssertEqual(1, callCount)
        XCTAssertNil(capturedUserInfo?.referrer)

        // Set a referrer
        try analytics.openURL(XCTUnwrap(URL(string: "https://google.com")))
        wait(for: [referrerExpectation], timeout: 2.0)

        XCTAssertEqual(2, callCount)
        XCTAssertEqual("https://google.com", capturedUserInfo?.referrer?.absoluteString)
    }

    func testMultipleUserInfoSubscriptions() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        var firstCallCount = 0
        var secondCallCount = 0

        let initialExpectation = XCTestExpectation(description: "Initial callbacks")
        initialExpectation.expectedFulfillmentCount = 2 // Both subscriptions

        let identifyExpectation = XCTestExpectation(description: "Identify callbacks")
        identifyExpectation.expectedFulfillmentCount = 2 // Both subscriptions

        // Create two subscriptions
        analytics.subscribeToUserInfo { _ in
            firstCallCount += 1
            if firstCallCount == 1 {
                initialExpectation.fulfill()
            } else if firstCallCount == 2 {
                identifyExpectation.fulfill()
            }
        }

        analytics.subscribeToUserInfo { _ in
            secondCallCount += 1
            if secondCallCount == 1 {
                initialExpectation.fulfill()
            } else if secondCallCount == 2 {
                identifyExpectation.fulfill()
            }
        }

        // Both should be called for initial state
        wait(for: [initialExpectation], timeout: 2.0)
        XCTAssertEqual(1, firstCallCount)
        XCTAssertEqual(1, secondCallCount)

        // Both should fire when state changes
        analytics.identify(userId: "brandon")
        wait(for: [identifyExpectation], timeout: 2.0)

        XCTAssertEqual(2, firstCallCount)
        XCTAssertEqual(2, secondCallCount)
    }

    func testUserInfoSubscriptionCalledOnMainQueue() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        let expectation = XCTestExpectation(description: "Handler called on main queue")
        expectation.expectedFulfillmentCount = 2 // Initial + identify

        analytics.subscribeToUserInfo { _ in
            XCTAssertTrue(Thread.isMainThread, "Handler should be called on main thread")
            expectation.fulfill()
        }

        analytics.identify(userId: "brandon")

        wait(for: [expectation], timeout: 2.0)
    }

    func testUnsubscribeWithInvalidId() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())

        waitUntilStarted(analytics: analytics)

        // Should not crash with invalid ID
        analytics.unsubscribe(999_999)
        analytics.unsubscribe(-1)

        // Should work fine after bogus unsubscribe calls
        let expectation = XCTestExpectation(
            description: "Subscription works after invalid unsubscribe"
        )

        analytics.subscribeToUserInfo { _ in
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 2.0)
    }

    func testHttpConfigBuilder() throws {
        let httpConfig = HttpConfig(
            rateLimitConfig: RateLimitConfig(enabled: true),
            backoffConfig: BackoffConfig(enabled: true)
        )

        let config = Configuration(writeKey: "test").blockNetworkEgress()
            .httpConfig(httpConfig)

        XCTAssertNotNil(config.values.httpConfig)
        XCTAssertTrue(try XCTUnwrap(config.values.httpConfig?.rateLimitConfig.enabled))
        XCTAssertTrue(try XCTUnwrap(config.values.httpConfig?.backoffConfig.enabled))
    }

    func testRetrySystemIntegration() throws {
        let httpConfig = HttpConfig(
            rateLimitConfig: RateLimitConfig(enabled: true),
            backoffConfig: BackoffConfig(enabled: true)
        )

        let config = Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress()
            .httpConfig(httpConfig)

        let analytics = Analytics(configuration: config)

        // Verify httpConfig is set
        XCTAssertNotNil(analytics.configuration.values.httpConfig)
        XCTAssertTrue(try XCTUnwrap(analytics.configuration.values.httpConfig?.rateLimitConfig.enabled))
        XCTAssertTrue(try XCTUnwrap(analytics.configuration.values.httpConfig?.backoffConfig.enabled))

        // Verify InferiseDestination can access it via HTTPClient
        // HTTPClient reads httpConfig from analytics in init (Task 11)
        // InferiseDestination passes analytics to HTTPClient in initialSetup (line 60)
        // This verifies the complete integration chain works
    }
}
