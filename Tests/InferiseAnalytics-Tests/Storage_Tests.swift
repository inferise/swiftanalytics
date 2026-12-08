//
//  Storage_Tests.swift
//  InferiseAnalytics-Tests
//
//  Created by Brandon Sneed on 1/7/21.
//

import XCTest
@testable import InferiseAnalytics

class StorageTests: XCTestCase {
    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testSettingsWrite() throws {
        let dummySettings = """
        {
            "integrations": {
              "Inferise": {
                "apiKey": "1234",
                "unbundledIntegrations": [],
                "addBundledMetadata": true
              }
            },
            "middlewareSettings": {
              "routingRules": [
                {
                  "transformers": [
                    [
                      {
                        "type": "allow_properties",
                        "config": {
                          "allow": {
                            "traits": null,
                            "context": null,
                            "_metadata": null,
                            "integrations": null,
                          }
                        }
                      }
                    ]
                  ]
                }
              ]
            },
          }
        """
        let jsonData = try XCTUnwrap(dummySettings.data(using: .utf8))
        let jsonSettings = try JSONSerialization.jsonObject(with: jsonData)

        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        analytics.storage.hardReset(doYouKnowHowToUseThis: true)
        analytics.waitUntilStarted()
        // this will crash if it fails.
        let json = try JSON(jsonSettings)
        analytics.storage.write(.settings, value: json)

        RunLoop.main.run(until: Date.distantPast)

        let result: JSON? = analytics.storage.read(.settings)

        XCTAssertNotNil(result)
    }

    func testBasicWriting() {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        analytics.waitUntilStarted()
        analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

        let userInfo: UserInfo? = analytics.store.currentState()
        XCTAssertNotNil(userInfo)
        XCTAssertTrue(userInfo?.userId == "brandon")

        let deadline = Date(timeIntervalSinceNow: 2)
        while analytics.storage.userDefaults.string(forKey: Storage.Constants.userId.rawValue) != "brandon",
              Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }

        if let userId = analytics.storage.userDefaults.string(forKey: Storage.Constants.userId.rawValue) {
            XCTAssertTrue(userId == "brandon")
        } else {
            XCTFail("Could not read from storage the userId")
        }
    }

    func testEventWriting() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey()).blockNetworkEgress())
        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        analytics.waitUntilStarted()

        let existing = analytics.storage.read(.events)?.dataFiles
        XCTAssertNil(existing)

        var event = try IdentifyEvent(userId: "brandon1", traits: JSON(with: MyTraits(email: "blah@blah.com")))
        analytics.storage.write(.events, value: event)

        event = try IdentifyEvent(userId: "brandon2", traits: JSON(with: MyTraits(email: "blah@blah.com")))
        analytics.storage.write(.events, value: event)

        event = try IdentifyEvent(userId: "brandon3", traits: JSON(with: MyTraits(email: "blah@blah.com")))
        analytics.storage.write(.events, value: event)

        let results = analytics.storage.read(.events)

        XCTAssertNotNil(results)

        let fileURL = try XCTUnwrap(results?.dataFiles?[0])

        XCTAssertTrue(fileURL.isFileURL)
        XCTAssertTrue(fileURL.lastPathComponent == "0-inferise-events.temp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL), options: []) as? [String: Any])

        let batch = try XCTUnwrap(json["batch"] as? [[String: Any]])
        let item1 = try XCTUnwrap(batch[0]["userId"] as? String)
        let item2 = try XCTUnwrap(batch[1]["userId"] as? String)
        let item3 = try XCTUnwrap(batch[2]["userId"] as? String)

        XCTAssertTrue(item1 == "brandon1")
        XCTAssertTrue(item2 == "brandon2")
        XCTAssertTrue(item3 == "brandon3")

        try analytics.storage.remove(data: XCTUnwrap(results?.removable))

        // make sure our original and temp files are named correctly, and gone.
        let originalFile = fileURL.deletingPathExtension()
        let tempFile = fileURL
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempFile.path))
    }

    func testFilePrepAndFinish() throws {
        let config = Configuration(writeKey: uniqueWriteKey())
            .storageMode(.diskAtURL(URL(fileURLWithPath: NSTemporaryDirectory())))
            .blockNetworkEgress()
        let analytics = Analytics(configuration: config)

        analytics.storage.hardReset(doYouKnowHowToUseThis: true)

        analytics.waitUntilStarted()

        var event = try IdentifyEvent(userId: "brandon1", traits: JSON(with: MyTraits(email: "blah@blah.com")))
        analytics.storage.write(.events, value: event)

        var results = analytics.storage.read(.events)

        XCTAssertNotNil(results)

        var fileURL = try XCTUnwrap(results?.dataFiles?[0])

        XCTAssertTrue(fileURL.isFileURL)
        XCTAssertTrue(fileURL.lastPathComponent == "0-inferise-events.temp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        event = try IdentifyEvent(userId: "brandon2", traits: JSON(with: MyTraits(email: "blah@blah.com")))
        analytics.storage.write(.events, value: event)

        results = analytics.storage.read(.events)

        XCTAssertNotNil(results)

        fileURL = try XCTUnwrap(results?.dataFiles?[1])

        XCTAssertTrue(fileURL.isFileURL)
        XCTAssertTrue(fileURL.lastPathComponent == "1-inferise-events.temp")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testMemoryStorageRolloff() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: uniqueWriteKey())
            .storageMode(.memory(10))
            .setTrackedApplicationLifecycleEvents(.none)
            .flushInterval(9999)
            .flushAt(9999)
            .blockNetworkEgress())

        analytics.waitUntilStarted()

        XCTAssertEqual(analytics.storage.dataStore.count, 0)

        for index in 0..<9 {
            analytics.track(name: "Event \(index)")
        }

        let second = try XCTUnwrap(analytics.storage.dataStore.fetch(count: 2)?.removable?[1] as? UUID)

        XCTAssertEqual(analytics.storage.dataStore.count, 9)
        analytics.track(name: "Event 10")
        XCTAssertEqual(analytics.storage.dataStore.count, 10)
        analytics.track(name: "Event 11")
        XCTAssertEqual(analytics.storage.dataStore.count, 10)

        let events = try XCTUnwrap(analytics.storage.read(.events))
        // see that the first one "Event 0" went away
        XCTAssertEqual(events.removable?[0] as? UUID, second)

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(events.data)) as? [String: Any])
        let batch = try XCTUnwrap(json["batch"] as? [Any])
        XCTAssertEqual(batch.count, 10)

        waitUntilFinished(analytics: analytics)
    }

    func testMemoryStorageSizeLimitsSync() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: "testMemorySync")
            .storageMode(.memory(10_000_000_000))
            .operatingMode(.synchronous)
            .setTrackedApplicationLifecycleEvents(.none)
            .flushAt(9_999_999_999)
            .flushInterval(9_999_999_999)
            .blockNetworkEgress())

        analytics.waitUntilStarted()

        XCTAssertEqual(analytics.storage.dataStore.count, 0)

        analytics.track(name: "First Event")

        // write 475000 bytes worth of events (approx 602) + some extra
        for index in 0..<900 {
            analytics.track(name: "Event \(index)")
        }

        let dataCount = try XCTUnwrap(analytics.storage.read(.events)?.removable?.count)
        let totalCount = analytics.storage.dataStore.count

        XCTAssertGreaterThan(dataCount, 0)
        XCTAssertGreaterThanOrEqual(totalCount, dataCount)

        let events = try XCTUnwrap(analytics.storage.read(.events))
        XCTAssertTrue(try XCTUnwrap(events.data?.count) < 500_000)

        // just to be sure we can serialize the thing .. this will crash if it fails.
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(events.data)) as? [String: Any])
        let batch = try XCTUnwrap(json["batch"] as? [Any])

        // batch counts won't be equal every test.  fields within each event
        // changes like timestamp, os version, userAgent, etc etc.  so this
        // is the best we can really do.  Be sure it's not ALL of them.
        XCTAssertTrue(batch.count < 900)

        // should be sync cuz that's our operating mode
        analytics.flush {}

        // we flushed them all
        let remaining = analytics.storage.read(.events)
        XCTAssertNil(remaining)
    }

    func testMemoryStorageSizeLimitsAsync() throws {
        let analytics = Analytics(configuration: Configuration(writeKey: "testMemoryAsync")
            .storageMode(.memory(10_000_000_000))
            .operatingMode(.asynchronous)
            .setTrackedApplicationLifecycleEvents(.none)
            .flushAt(9_999_999_999)
            .flushInterval(9_999_999_999)
            .blockNetworkEgress())

        analytics.waitUntilStarted()

        XCTAssertEqual(analytics.storage.dataStore.count, 0)

        analytics.track(name: "First Event")

        // write 475000 bytes worth of events (approx 602) + some extra
        for index in 0..<900 {
            analytics.track(name: "Event \(index)")
        }

        let dataCount = try XCTUnwrap(analytics.storage.read(.events)?.removable?.count)
        let totalCount = analytics.storage.dataStore.count

        XCTAssertGreaterThan(dataCount, 0)
        XCTAssertGreaterThanOrEqual(totalCount, dataCount)

        let events = try XCTUnwrap(analytics.storage.read(.events))
        XCTAssertTrue(try XCTUnwrap(events.data?.count) < 500_000)

        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(events.data)) as? [String: Any])
        let batch = try XCTUnwrap(json["batch"] as? [Any])
        // batch counts won't be equal every test.  fields within each event
        // changes like timestamp, os version, userAgent, etc etc.  so this
        // is the best we can really do.  Be sure it's not ALL of them.
        XCTAssertTrue(batch.count < 900)

        // should be sync cuz that's our operating mode
        @Atomic var done = false
        analytics.flush {
            _done.set(true)
        }

        while !done {
            RunLoop.main.run(until: .distantPast)
        }

        // we flushed them all, not just the first batch
        let remaining = analytics.storage.read(.events)
        XCTAssertNil(remaining)
    }

    func testMigrationFromOldLocation() throws {
        let writeKey = "test-migration"
        let fm = FileManager.default

        // Clean slate — remove the storage dir from both possible locations
        let appSupportURL = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let newStorageDir = appSupportURL.appendingPathComponent("inferise")
        if fm.fileExists(atPath: newStorageDir.path) {
            try fm.removeItem(at: newStorageDir)
        }

        let cachesURL = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let cachesStorageDir = cachesURL.appendingPathComponent("inferise")
        if fm.fileExists(atPath: cachesStorageDir.path) {
            try fm.removeItem(at: cachesStorageDir)
        }

        // Create fake old data in the platform-specific old location
        #if (os(iOS) || os(watchOS)) && !targetEnvironment(macCatalyst)
            let oldSearchPath = FileManager.SearchPathDirectory.documentDirectory
        #else
            let oldSearchPath = FileManager.SearchPathDirectory.cachesDirectory
        #endif

        let oldBaseURL = fm.urls(for: oldSearchPath, in: .userDomainMask)[0]
        let oldStorageDir = oldBaseURL.appendingPathComponent("inferise/\(writeKey)")
        try fm.createDirectory(at: oldStorageDir, withIntermediateDirectories: true, attributes: nil)

        // Write some fake event files
        let testFile1 = oldStorageDir.appendingPathComponent("0-inferise-events.temp")
        let testFile2 = oldStorageDir.appendingPathComponent("1-inferise-events.temp")
        try "fake event data 1".write(to: testFile1, atomically: true, encoding: .utf8)
        try "fake event data 2".write(to: testFile2, atomically: true, encoding: .utf8)

        // Trigger migration
        let resultURL = eventStorageDirectory(writeKey: writeKey)

        // Verify data is accessible at the result location
        XCTAssertTrue(fm.fileExists(atPath: resultURL.path))
        XCTAssertTrue(fm.fileExists(atPath: resultURL.appendingPathComponent("0-inferise-events.temp").path))
        XCTAssertTrue(fm.fileExists(atPath: resultURL.appendingPathComponent("1-inferise-events.temp").path))

        // On tvOS, old and new locations are both .cachesDirectory, so
        // migration is correctly a no-op — data is already in place.
        // On other platforms, verify old directory was moved.
        #if !os(tvOS)
            XCTAssertFalse(fm.fileExists(atPath: oldStorageDir.path))
        #endif

        // Clean up
        if fm.fileExists(atPath: newStorageDir.path) {
            try fm.removeItem(at: newStorageDir)
        }
        if fm.fileExists(atPath: cachesStorageDir.path) {
            try fm.removeItem(at: cachesStorageDir)
        }
    }
}
