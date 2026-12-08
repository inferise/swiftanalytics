//
//  HTTPClient_Tests.swift
//  InferiseAnalytics-Tests
//
//  Created by Brandon Sneed on 1/21/21.
//

#if !os(Linux) && !os(Windows)

    import XCTest
    @testable import InferiseAnalytics

    class HTTPClientTests: XCTestCase {
        override func setUpWithError() throws {
            // Put setup code here. This method is called before the invocation of each test method in the class.
            RestrictedHTTPSession.reset()
        }

        override func tearDownWithError() throws {
            // Put teardown code here. This method is called after the invocation of each test method in the class.
        }

        func testCustomHTTPSessionUpload() {
            // Use a specific writekey to this test so we do not collide with other cached items.
            let analytics = Analytics(
                configuration: Configuration(writeKey: "testCustomSesh")
                    .flushInterval(9999)
                    .flushAt(9999)
                    .httpSession(RestrictedHTTPSession())
            )

            waitUntilStarted(analytics: analytics)

            analytics.storage.hardReset(doYouKnowHowToUseThis: true)

            analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

            let flushDone = XCTestExpectation(description: "flush done")
            analytics.flush {
                flushDone.fulfill()
            }

            wait(for: [flushDone])

            XCTAssertEqual(RestrictedHTTPSession.fileUploads, 1)
        }

        func testDefaultHTTPSessionUpload() {
            // Use a specific writekey to this test so we do not collide with other cached items.
            let analytics = Analytics(
                configuration: Configuration(writeKey: "testDefaultSesh")
                    .flushInterval(9999)
                    .flushAt(9999)
            )

            // reach in and set it, would be the same as the default ultimately
            let destination = analytics.find(pluginType: InferiseDestination.self)
            XCTAssertTrue(!(destination?.httpClient?.session is RestrictedHTTPSession))
            XCTAssertTrue(destination?.httpClient?.session is URLSession)
            destination?.httpClient?.session = RestrictedHTTPSession()

            waitUntilStarted(analytics: analytics)

            analytics.storage.hardReset(doYouKnowHowToUseThis: true)

            analytics.identify(userId: "brandon", traits: MyTraits(email: "blah@blah.com"))

            let flushDone = XCTestExpectation(description: "flush done")
            analytics.flush {
                flushDone.fulfill()
            }

            wait(for: [flushDone])

            XCTAssertEqual(RestrictedHTTPSession.fileUploads, 1)
        }

        func testDefaultHTTPSessionBlocksLiveNetworkDuringUnitTests() {
            let savedHandler = BlockedUnitTestURLProtocol.onBlockedRequest
            defer { BlockedUnitTestURLProtocol.onBlockedRequest = savedHandler }

            var blockedURLs: [URL] = []
            let blockedLock = NSLock()
            BlockedUnitTestURLProtocol.onBlockedRequest = { request in
                guard let url = request.url else { return }
                blockedLock.lock()
                blockedURLs.append(url)
                blockedLock.unlock()
            }

            let analytics = Analytics(
                configuration: Configuration(writeKey: uniqueWriteKey())
                    .flushInterval(9999)
                    .flushAt(9999)
            )
            waitUntilStarted(analytics: analytics)
            analytics.storage.hardReset(doYouKnowHowToUseThis: true)
            analytics.track(name: "should not hit network")

            let flushDone = XCTestExpectation(description: "flush completed locally")
            analytics.flush {
                flushDone.fulfill()
            }
            wait(for: [flushDone], timeout: 5.0)

            blockedLock.lock()
            let interceptedCount = blockedURLs.count
            blockedLock.unlock()
            XCTAssertEqual(interceptedCount, 1)
            analytics.storage.hardReset(doYouKnowHowToUseThis: true)
        }
    }

#endif
