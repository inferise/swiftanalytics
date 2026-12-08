//
//  CheckSettingsDebounce_Tests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

class CheckSettingsDebounceTests: XCTestCase {
    override func setUpWithError() throws {}

    func testCheckSettingsIfNeededFiresOnFirstCall() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        waitUntilStarted(analytics: analytics)
        analytics.recordSettingsCheckTimestamp(.distantPast)

        let before = analytics.lastSettingsCheck
        analytics.checkSettingsIfNeeded()
        XCTAssertGreaterThan(analytics.lastSettingsCheck, before)
    }

    func testCheckSettingsIfNeededIsDebouncedWithinWindow() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        waitUntilStarted(analytics: analytics)

        analytics.checkSettingsIfNeeded()
        let firstStamp = analytics.lastSettingsCheck
        analytics.checkSettingsIfNeeded()

        XCTAssertEqual(analytics.lastSettingsCheck, firstStamp)
    }

    func testCheckSettingsIfNeededFiresAgainAfterWindow() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        waitUntilStarted(analytics: analytics)

        analytics.checkSettingsIfNeeded()
        analytics.recordSettingsCheckTimestamp(.distantPast)

        let before = analytics.lastSettingsCheck
        analytics.checkSettingsIfNeeded()
        XCTAssertGreaterThan(analytics.lastSettingsCheck, before)
    }

    func testCheckSettingsAlwaysUpdatesTimestamp() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        waitUntilStarted(analytics: analytics)
        analytics.recordSettingsCheckTimestamp(.distantPast)

        analytics.checkSettings()

        XCTAssertGreaterThan(analytics.lastSettingsCheck, .distantPast)
    }
}
