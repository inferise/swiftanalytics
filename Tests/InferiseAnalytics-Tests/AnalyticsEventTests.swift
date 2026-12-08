//
//  AnalyticsEventTests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

/// Unit tests covering AnalyticsEventTests.
final class AnalyticsEventTests: XCTestCase {
    func testTrack() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "test track")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(trackEvent?.event == "test track")
        XCTAssertTrue(trackEvent?.type == "track")
    }

    func testIdentify() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        // traits should be an empty object.
        let currentTraits = analytics.traits()
        XCTAssertNotNil(currentTraits)
        XCTAssertTrue(currentTraits?.isEmpty == true)

        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let identifyEvent: IdentifyEvent? = outputReader.lastEvent as? IdentifyEvent
        XCTAssertTrue(identifyEvent?.userId == "brandon")
        let traits = identifyEvent?.traits?.dictionaryValue
        XCTAssertTrue(traits?["email"] as? String == "blah@blah.com")

        analytics.reset()

        let emptyTraits = analytics.traits()
        XCTAssertNotNil(emptyTraits)
        XCTAssertTrue(emptyTraits?.isEmpty == true)
    }

    func testUserIdAndTraitsPersistCorrectly() {
        let writeKey = uniqueWriteKey()
        Storage.hardSettingsReset(writeKey: writeKey)
        let analytics = Analytics(configuration: Configuration(writeKey: writeKey).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let identifyEvent: IdentifyEvent? = outputReader.lastEvent as? IdentifyEvent
        XCTAssertTrue(identifyEvent?.userId == "brandon")
        let traits = identifyEvent?.traits?.dictionaryValue
        XCTAssertTrue(traits?["email"] as? String == "blah@blah.com")

        analytics.track(name: "test")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(trackEvent?.userId == "brandon")
        let trackTraits = trackEvent?.context?.dictionaryValue?["traits"] as? [String: Any]
        XCTAssertNil(trackTraits)

        let analyticsTraits: MyTraits? = analytics.traits()
        XCTAssertEqual("blah@blah.com", analyticsTraits?.email)
    }

    func testScreen() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.screen(title: "screen1", category: "category1")

        let screen1Event: ScreenEvent? = outputReader.lastEvent as? ScreenEvent
        XCTAssertTrue(screen1Event?.name == "screen1")
        XCTAssertTrue(screen1Event?.category == "category1")

        analytics.screen(
            title: "screen2", category: "category2", properties: MyTraits(email: "blah@blah.com")
        )

        let screen2Event: ScreenEvent? = outputReader.lastEvent as? ScreenEvent
        XCTAssertTrue(screen2Event?.name == "screen2")
        XCTAssertTrue(screen2Event?.category == "category2")
        let props = screen2Event?.properties?.dictionaryValue
        XCTAssertTrue(props?["email"] as? String == "blah@blah.com")
    }

    func testGroup() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.group(groupId: "1234")

        let group1Event: GroupEvent? = outputReader.lastEvent as? GroupEvent
        XCTAssertTrue(group1Event?.groupId == "1234")

        analytics.group(groupId: "4567", traits: MyTraits(email: "blah@blah.com"))

        let group2Event: GroupEvent? = outputReader.lastEvent as? GroupEvent
        XCTAssertTrue(group2Event?.groupId == "4567")
        let props = group2Event?.traits?.dictionaryValue
        XCTAssertTrue(props?["email"] as? String == "blah@blah.com")
    }

    func testReset() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let identifyEvent: IdentifyEvent? = outputReader.lastEvent as? IdentifyEvent
        XCTAssertTrue(identifyEvent?.userId == "brandon")
        let traits = identifyEvent?.traits?.dictionaryValue
        XCTAssertTrue(traits?["email"] as? String == "blah@blah.com")

        let currentAnonId = analytics.anonymousId
        let currentUserInfo: UserInfo? = analytics.store.currentState()

        analytics.reset()

        let newAnonId = analytics.anonymousId
        let newUserInfo: UserInfo? = analytics.store.currentState()
        XCTAssertNotEqual(currentAnonId, newAnonId)
        XCTAssertNotEqual(currentUserInfo?.anonymousId, newUserInfo?.anonymousId)
        XCTAssertNotEqual(currentUserInfo?.userId, newUserInfo?.userId)
        XCTAssertNotEqual(currentUserInfo?.traits, newUserInfo?.traits)
    }

    func testFlush() throws {
        // Use a specific writekey to this test so we do not collide with other cached items.
        let analytics = Analytics(
            configuration: Configuration(writeKey: "testFlush_do_not_reuse_this_writekey").blockNetworkEgress()
                .flushInterval(9999).flushAt(9999)
        )

        waitUntilStarted(analytics: analytics)

        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let currentBatchCount = try XCTUnwrap(analytics.storage.read(.events)?.dataFiles?.count)

        analytics.flush()
        analytics.track(name: "test")

        let batches = try XCTUnwrap(analytics.storage.read(.events)?.dataFiles)
        let newBatchCount = batches.count
        // 1 new temp file
        XCTAssertTrue(
            newBatchCount == currentBatchCount + 1,
            "New Count (\(newBatchCount)) should be \(currentBatchCount) + 1"
        )
    }

    func testEnabled() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "enabled")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(trackEvent?.event == "enabled")

        outputReader.lastEvent = nil
        analytics.enabled = false
        analytics.track(name: "notEnabled")

        let noEvent = outputReader.lastEvent
        XCTAssertNil(noEvent)

        analytics.enabled = true
        analytics.track(name: "enabled")

        let newEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertTrue(newEvent?.event == "enabled")
    }

    func testSetFlushIntervalAfter() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let intervalPolicy = IntervalBasedFlushPolicy(interval: 35)
        analytics.add(flushPolicy: intervalPolicy)

        waitUntilStarted(analytics: analytics)

        XCTAssertTrue(intervalPolicy.flushTimer?.interval == 35)

        analytics.flushInterval = 60

        RunLoop.main.run(until: Date.distantPast)

        XCTAssertTrue(intervalPolicy.flushTimer?.interval == 60)
    }

    func testSetFlushAtAfter() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let countPolicy = CountBasedFlushPolicy(count: 23)
        analytics.add(flushPolicy: countPolicy)

        waitUntilStarted(analytics: analytics)

        XCTAssertTrue(analytics.configuration.values.flushAt == 23)

        analytics.flushAt = 1

        let event = TrackEvent(event: "blah", properties: nil)

        countPolicy.updateState(event: event)

        RunLoop.main.run(until: Date.distantPast)

        XCTAssertTrue(countPolicy.shouldFlush() == true)
        XCTAssertTrue(analytics.configuration.values.flushAt == 1)
    }

    func testPurgeStorage() throws {
        // Use a specific writekey to this test so we do not collide with other cached items.
        let analytics = Analytics(
            configuration: Configuration(writeKey: "testFlush_do_not_reuse_this_writekey_either")
                .flushInterval(9999)
                .flushAt(9999)
                .operatingMode(.synchronous)
                .blockNetworkEgress()
        )

        waitUntilStarted(analytics: analytics)

        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let currentPendingCount = try XCTUnwrap(analytics.pendingUploads?.count)

        XCTAssertEqual(currentPendingCount, 1)

        analytics.flush()
        analytics.track(name: "test")

        analytics.flush()
        analytics.track(name: "test")

        analytics.flush()
        analytics.track(name: "test")

        let newPendingCount = try XCTUnwrap(analytics.pendingUploads?.count)
        XCTAssertEqual(newPendingCount, 1)

        let pending = try XCTUnwrap(analytics.pendingUploads)
        try analytics.purgeStorage(fileURL: XCTUnwrap(pending.first))
        XCTAssertNil(analytics.pendingUploads)

        analytics.purgeStorage()
        XCTAssertNil(analytics.pendingUploads)
    }

    func testVersion() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "whataversion")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let context = trackEvent?.context?.dictionaryValue
        let eventVersion = context?[keyPath: "library.version"] as? String
        let analyticsVersion = analytics.version()

        XCTAssertEqual(eventVersion, analyticsVersion)
    }
}
