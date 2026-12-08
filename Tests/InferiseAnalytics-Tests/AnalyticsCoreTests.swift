//
//  AnalyticsCoreTests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

/// Unit tests covering AnalyticsCoreTests.
final class AnalyticsCoreTests: XCTestCase {
    override func setUpWithError() throws {}

    func testBaseEventCreation() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let myDestination = MyDestination()
        myDestination.add(plugin: GooberPlugin())

        analytics.add(plugin: ZiggyPlugin())
        analytics.add(plugin: myDestination)

        let traits = MyTraits(email: "brandon@redf.net")
        analytics.identify(userId: "brandon", traits: traits)

        waitUntilStarted(analytics: analytics)
        checkIfLeaked(analytics)
    }

    func testPluginConfigure() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let ziggy = ZiggyPlugin()
        let myDestination = MyDestination()
        let goober = GooberPlugin()
        myDestination.add(plugin: goober)

        analytics.add(plugin: ziggy)
        analytics.add(plugin: myDestination)

        XCTAssertNotNil(ziggy.analytics)
        XCTAssertNotNil(myDestination.analytics)
        XCTAssertNotNil(goober.analytics)

        waitUntilStarted(analytics: analytics)
    }

    func testPluginRemove() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let myDestination = MyDestination()
        myDestination.add(plugin: GooberPlugin())

        let expectation = XCTestExpectation(description: "Ziggy Expectation")
        let ziggy = ZiggyPlugin()
        ziggy.completion = {
            expectation.fulfill()
        }
        analytics.add(plugin: ziggy)
        analytics.add(plugin: myDestination)

        let traits = MyTraits(email: "brandon@redf.net")
        analytics.identify(userId: "brandon", traits: traits)
        analytics.remove(plugin: ziggy)

        wait(for: [expectation], timeout: .infinity)
    }

    func testDestinationInitialUpdateOnlyOnce() throws {
        let writeKey = uniqueWriteKey()
        // need to clear settings for this one.
        UserDefaults.standard.removePersistentDomain(forName: "com.inferise.storage.\(writeKey)")

        let expectation = XCTestExpectation(description: "MyDestination Expectation")
        let myDestination = MyDestination {
            expectation.fulfill()
            return true
        }

        var settings = Settings(writeKey: writeKey)
        if let existing = settings.integrations?.dictionaryValue {
            var newIntegrations = existing
            newIntegrations[myDestination.key] = true
            settings.integrations = try JSON(newIntegrations)
        }
        let configuration = Configuration(writeKey: writeKey).blockNetworkEgress()
        configuration.defaultSettings(settings)
        let analytics = Analytics(configuration: configuration)

        let ziggy1 = ZiggyPlugin()
        analytics.add(plugin: myDestination)
        analytics.add(plugin: ziggy1)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "testDestinationEnabled")

        let ziggy2 = ZiggyPlugin()
        analytics.add(plugin: ziggy2)

        let dest = analytics.find(key: myDestination.key)
        XCTAssertNotNil(dest)
        XCTAssertTrue(dest is MyDestination)

        wait(for: [expectation], timeout: .infinity)

        XCTAssertEqual(myDestination.receivedInitialUpdate, 1)
        XCTAssertEqual(ziggy1.receivedInitialUpdate, 1)
        XCTAssertEqual(ziggy2.receivedInitialUpdate, 1)

        checkIfLeaked(analytics)
    }

    func testDestinationEnabled() throws {
        let writeKey = uniqueWriteKey()
        // need to clear settings for this one.
        UserDefaults.standard.removePersistentDomain(forName: "com.inferise.storage.\(writeKey)")

        let expectation = XCTestExpectation(description: "MyDestination Expectation")
        let myDestination = MyDestination {
            expectation.fulfill()
            return true
        }

        var settings = Settings(writeKey: writeKey)
        if let existing = settings.integrations?.dictionaryValue {
            var newIntegrations = existing
            newIntegrations[myDestination.key] = true
            settings.integrations = try JSON(newIntegrations)
        }
        let configuration = Configuration(writeKey: writeKey).blockNetworkEgress()
        configuration.defaultSettings(settings)
        let analytics = Analytics(configuration: configuration)

        analytics.add(plugin: myDestination)

        waitUntilStarted(analytics: analytics)

        analytics.track(name: "testDestinationEnabled")

        let dest = analytics.find(key: myDestination.key)
        XCTAssertNotNil(dest)
        XCTAssertTrue(dest is MyDestination)

        wait(for: [expectation], timeout: .infinity)
    }

    // Linux & Windows don't support XCTExpectFailure
    /* #if !os(Linux) && !os(Windows)
         func testDestinationNotEnabled() {
             // need to clear settings for this one.
             UserDefaults.standard.removePersistentDomain(forName: "com.inferise.storage.test")

             let expectation = XCTestExpectation(description: "MyDestination Expectation")
             let myDestination = MyDestination(disabled: true) {
                 expectation.fulfill()
                 print("called")
                 return true
             }

             let configuration = Configuration(writeKey: "testDestNotEnabled").blockNetworkEgress()
             let analytics = Analytics(configuration: configuration)

             analytics.add(plugin: myDestination)

             waitUntilStarted(analytics: analytics)

             analytics.track(name: "testDestinationEnabled")

             /*
              NOTE: It appears this is causing a failure
                    when the wait expires despite it being expected.
                    Disabling for now.
              */
             XCTExpectFailure {
                 wait(for: [expectation], timeout: 1.0)
             }
         }
     #endif */

    func testAnonymousId() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let anonId = analytics.anonymousId

        XCTAssertFalse(anonId.isEmpty)
        XCTAssertTrue(anonId.count == 36) // it's a UUID y0.
        waitUntilStarted(analytics: analytics)
    }

    func testContext() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        // add a referrer
        try analytics.openURL(XCTUnwrap(URL(string: "https://google.com")))

        analytics.track(name: "token check")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let context = trackEvent?.context?.dictionaryValue
        // Verify that context isn't empty here.
        // We need to verify the values but will do that in separate platform specific tests.
        XCTAssertNotNil(context)
        XCTAssertNotNil(context?["screen"], "screen missing!")
        XCTAssertNotNil(context?["network"], "network missing!")
        XCTAssertNotNil(context?["os"], "os missing!")
        XCTAssertNotNil(context?["timezone"], "timezone missing!")
        XCTAssertNotNil(context?["library"], "library missing!")
        XCTAssertNotNil(context?["device"], "device missing!")

        let referrer = try XCTUnwrap(context?["referrer"] as? [String: Any])
        XCTAssertEqual(referrer["url"] as? String, "https://google.com")

        // these keys not present on linux or Windows
        #if !os(Linux) && !os(Windows)
            XCTAssertNotNil(context?["app"], "app missing!")
            XCTAssertNotNil(context?["locale"], "locale missing!")
        #endif
    }

    func testContextWithUserAgent() throws {
        let configuration = Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress()
        configuration.userAgent("testing user agent")
        let analytics = Analytics(configuration: configuration)
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        // add a referrer
        try analytics.openURL(XCTUnwrap(URL(string: "https://google.com")))

        analytics.track(name: "token check")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let context = trackEvent?.context?.dictionaryValue
        // Verify that context isn't empty here.
        // We need to verify the values but will do that in separate platform specific tests.
        XCTAssertNotNil(context)
        XCTAssertNotNil(context?["screen"], "screen missing!")
        XCTAssertNotNil(context?["network"], "network missing!")
        XCTAssertNotNil(context?["os"], "os missing!")
        XCTAssertNotNil(context?["timezone"], "timezone missing!")
        XCTAssertNotNil(context?["library"], "library missing!")
        XCTAssertNotNil(context?["device"], "device missing!")

        let referrer = try XCTUnwrap(context?["referrer"] as? [String: Any])
        XCTAssertEqual(referrer["url"] as? String, "https://google.com")

        // these keys not present on linux
        #if !os(Linux) && !os(Windows)
            XCTAssertNotNil(context?["app"], "app missing!")
            XCTAssertNotNil(context?["locale"], "locale missing!")
        #endif
    }

    func testDeviceToken() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        analytics.setDeviceToken("1234")
        analytics.track(name: "token check")

        let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        let device = trackEvent?.context?.dictionaryValue
        let token = device?[keyPath: "device.token"] as? String
        XCTAssertTrue(token == "1234")
    }

    #if os(iOS) || os(tvOS) || os(visionOS) || targetEnvironment(macCatalyst)
        func testDeviceTokenData() {
            let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
            let outputReader = OutputReaderPlugin()
            analytics.add(plugin: outputReader)

            waitUntilStarted(analytics: analytics)

            let dataToken = UUID().asData()
            analytics.registeredForRemoteNotifications(deviceToken: dataToken)
            analytics.track(name: "token check")

            let trackEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
            let device = trackEvent?.context?.dictionaryValue
            let token = device?[keyPath: "device.token"] as? String
            XCTAssertTrue(token?.count == 32) // it's a uuid w/o the dashes.  36 becomes 32.
        }
    #endif

    func testOpenURL() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        let outputReader = OutputReaderPlugin()
        analytics.add(plugin: outputReader)

        waitUntilStarted(analytics: analytics)

        let url = try XCTUnwrap(URL(string: "https://blah.com"))

        // you ain't got no options Lt. Dan!
        analytics.openURL(url)
        let urlEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertEqual(urlEvent?.properties?.dictionaryValue?["url"] as? String, "https://blah.com")

        // Anyway, like I was sayin' ...
        let options = [
            "Shrimp": [
                "Description": "Fruit of the sea",
                "CookingMethods": [
                    "barbecue",
                    "boil",
                    "broil",
                    "bake",
                    "saute",
                    "fried (implied)",
                ],
                "Types": [
                    "shrimp kabobs",
                    "shrimp gumbo",
                    "pan fried",
                    "deep fried",
                    "stir fried",
                    "pineapple shrimp",
                    "lemon shrimp",
                    "coconut shrimp",
                    "pepper shrimp",
                    "shrimp soup",
                    "shrimp stew",
                    "shrimp salad",
                    "shrimp and potatoes",
                    "shrimp burger",
                    "shrimp sandwich",
                    "That- that's about it",
                ],
            ],
        ]

        analytics.openURL(url, options: options)
        let urlOptionEvent: TrackEvent? = outputReader.lastEvent as? TrackEvent
        XCTAssertEqual(
            urlOptionEvent?.properties?.dictionaryValue?["url"] as? String, "https://blah.com"
        )
        XCTAssertNotNil(try XCTUnwrap(urlOptionEvent?.properties?.dictionaryValue?["Shrimp"]))
    }
}
