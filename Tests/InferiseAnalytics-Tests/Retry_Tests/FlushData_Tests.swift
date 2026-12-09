#if !os(Linux) && !os(Windows)

    import XCTest
    @testable import InferiseAnalytics

    // MARK: - Mock HTTP session with configurable responses

    private class MockTask: UploadTask, DataTask {
        var state: URLSessionTask.State = .completed
        func resume() {}
    }

    private class ConfigurableHTTPSession: HTTPSession {
        /// Status code returned by upload calls
        var uploadStatusCode: Int = 200
        /// Extra headers on upload responses (e.g. Retry-After)
        var uploadHeaders: [String: String] = [:]
        /// When true, upload returns a network error instead of an HTTP response
        var shouldError: Bool = false
        /// Tracks upload requests (data uploads)
        var dataUploadCount: Int = 0

        func uploadTask(with request: URLRequest, fromFile file: URL,
                        completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void) -> MockTask {
            let task = MockTask()
            let statusCode = self.uploadStatusCode
            let headers = self.uploadHeaders
            let error = self.shouldError
            DispatchQueue.global().async {
                if error {
                    completionHandler(nil, nil, NSError(domain: "test", code: -1))
                } else {
                    let fallbackURL = URL(fileURLWithPath: "/")
                    let resp = HTTPURLResponse(url: request.url ?? fallbackURL, statusCode: statusCode, httpVersion: nil, headerFields: headers)
                    completionHandler(nil, resp, nil)
                }
            }
            return task
        }

        func uploadTask(with request: URLRequest, from bodyData: Data?,
                        completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void) -> MockTask {
            self.dataUploadCount += 1
            let task = MockTask()
            let statusCode = self.uploadStatusCode
            let headers = self.uploadHeaders
            let error = self.shouldError
            DispatchQueue.global().async {
                if error {
                    completionHandler(nil, nil, NSError(domain: "test", code: -1))
                } else {
                    let fallbackURL = URL(fileURLWithPath: "/")
                    let resp = HTTPURLResponse(url: request.url ?? fallbackURL, statusCode: statusCode, httpVersion: nil, headerFields: headers)
                    completionHandler(nil, resp, nil)
                }
            }
            return task
        }

        func dataTask(with request: URLRequest,
                      completionHandler: @escaping @Sendable (Data?, URLResponse?, (any Error)?) -> Void) -> MockTask {
            let task = MockTask()
            // Settings requests — always succeed
            DispatchQueue.global().async {
                let fallbackURL = URL(fileURLWithPath: "/")
                let resp = HTTPURLResponse(url: request.url ?? fallbackURL, statusCode: 200, httpVersion: nil, headerFields: nil)
                let settings = Data("""
                {"integrations":{"Inferise":{"apiKey":"test"}},"plan":{"track":{"__default":{"enabled":true}}}}
                """.utf8)
                completionHandler(settings, resp, nil)
            }
            return task
        }

        func finishTasksAndInvalidate() {}
    }

    // MARK: - Helper to create memory-mode analytics with configurable session

    private func makeMemoryAnalytics(
        session: ConfigurableHTTPSession,
        httpConfig: HttpConfig? = nil,
        flushAt: Int = 1
    ) -> Analytics {
        var config = Configuration(writeKey: uniqueWriteKey())
            .flushInterval(9999)
            .flushAt(flushAt)
            .operatingMode(.synchronous)
            .storageMode(.memory(100))
            .httpSession(session)

        if let httpConfig {
            config = config.httpConfig(httpConfig)
        }

        let analytics = Analytics(configuration: config)
        waitUntilStarted(analytics: analytics)
        return analytics
    }

    // MARK: - Tests

    class FlushDataTests: XCTestCase {
        // MARK: CDN httpConfig parsing (InferiseDestination lines 83-96)

        func testUpdateSettingsWithHttpConfigRebuildsHTTPClient() throws {
            let session = ConfigurableHTTPSession()
            let analytics = makeMemoryAnalytics(session: session)

            let destination = try XCTUnwrap(analytics.find(pluginType: InferiseDestination.self))
            let originalClient = destination.httpClient

            // Construct settings with httpConfig in integrations
            let settingsJSON = """
            {
                "integrations": {
                    "Inferise": {
                        "apiKey": "test",
                        "httpConfig": {
                            "rateLimitConfig": { "enabled": true, "maxRetryCount": 10 },
                            "backoffConfig": { "enabled": true, "maxRetryCount": 5 }
                        }
                    }
                },
                "plan": { "track": { "__default": { "enabled": true } } }
            }
            """
            let settingsJSONData = Data(settingsJSON.utf8)

            let settings = try JSONDecoder.default.decode(Settings.self, from: settingsJSONData)
            destination.update(settings: settings, type: .initial)

            // HTTPClient should have been rebuilt
            XCTAssertFalse(destination.httpClient === originalClient)
        }

        // MARK: flushData batch isolation (InferiseDestination lines 252-264)

        func testFlushDataDropsBatchWhenMaxRetriesExceeded() {
            let session = ConfigurableHTTPSession()
            session.uploadStatusCode = 500

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true),
                backoffConfig: BackoffConfig(
                    enabled: true,
                    maxRetryCount: 1,
                    baseBackoffInterval: 0.1
                )
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 9999)
            analytics.track(name: "drop-test-event")

            // First flush: 500 → retry state records failure (count=1)
            self.flushAndWait(analytics)

            // Second flush: checkBatchUpload sees failureCount >= maxRetryCount → dropBatch
            self.flushAndWait(analytics)

            // After drop, storage should be empty
            XCTAssertFalse(analytics.storage.dataStore.hasData)
        }

        func testFlushDataSkipsBatchDuringBackoff() {
            let session = ConfigurableHTTPSession()
            session.uploadStatusCode = 500

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true),
                backoffConfig: BackoffConfig(
                    enabled: true,
                    maxRetryCount: 100, // won't hit drop
                    baseBackoffInterval: 60.0 // long backoff so we're still in skip window
                )
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 9999)
            analytics.track(name: "skip-test-event")

            // First flush: 500 → sets nextRetryTime = now + 60s
            self.flushAndWait(analytics)

            let uploadsBefore = session.dataUploadCount

            // Second flush: within backoff window → skipThisBatch, no upload attempted
            self.flushAndWait(analytics)

            // No new upload should have been attempted (skip)
            XCTAssertEqual(session.dataUploadCount, uploadsBefore)
            // Data should still be in storage (not removed)
            XCTAssertTrue(analytics.storage.dataStore.hasData)
        }

        // MARK: flushData network error handling

        func testFlushDataHandlesNetworkError() {
            let session = ConfigurableHTTPSession()
            session.shouldError = true

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true),
                backoffConfig: BackoffConfig(enabled: true)
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 9999)
            analytics.track(name: "error-test-event")

            // Flush with network error — should not crash/hang
            self.flushAndWait(analytics)

            // Data stays in storage after network error
            XCTAssertTrue(analytics.storage.dataStore.hasData)
        }

        // MARK: HTTPClient handleResponse updates retry state (lines 163-170)

        // and extractRetryAfter (lines 151-152)

        func testRetryAfterHeaderUpdatesState() {
            let session = ConfigurableHTTPSession()
            session.uploadStatusCode = 429
            session.uploadHeaders = ["Retry-After": "30"]

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true, maxRetryInterval: 300),
                backoffConfig: BackoffConfig(enabled: true)
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 9999)
            analytics.track(name: "rate-limit-event")

            self.flushAndWait(analytics)

            // Data should still be in storage (429 is retryable)
            XCTAssertTrue(analytics.storage.dataStore.hasData)
        }

        // MARK: Retry succeeds on subsequent flush

        func testFlushDataRetriesAfterServerError() {
            let session = ConfigurableHTTPSession()
            session.uploadStatusCode = 500

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true),
                backoffConfig: BackoffConfig(
                    enabled: true,
                    maxRetryCount: 100,
                    baseBackoffInterval: 0.01
                )
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 9999)
            analytics.track(name: "retry-event")

            // First flush: 500 → data stays
            self.flushAndWait(analytics)
            XCTAssertTrue(analytics.storage.dataStore.hasData)
            XCTAssertEqual(session.dataUploadCount, 1)

            // Wait past backoff window before retrying
            Thread.sleep(forTimeInterval: 0.15)

            // Switch to success and retry
            session.uploadStatusCode = 200
            self.flushAndWait(analytics)

            // Data should be delivered and removed
            XCTAssertFalse(analytics.storage.dataStore.hasData)
        }

        // MARK: Batch isolation — events don't cross-contaminate

        func testMemoryModeBatchIsolation() {
            let session = ConfigurableHTTPSession()
            session.uploadStatusCode = 500

            let httpConfig = HttpConfig(
                rateLimitConfig: RateLimitConfig(enabled: true),
                backoffConfig: BackoffConfig(
                    enabled: true,
                    maxRetryCount: 100,
                    baseBackoffInterval: 0.01
                )
            )

            let analytics = makeMemoryAnalytics(session: session, httpConfig: httpConfig, flushAt: 1)

            // Queue first event — auto-flush will fail with 500
            analytics.track(name: "event-1")
            self.waitUntil { session.dataUploadCount >= 1 }

            // Switch to 200 for subsequent
            session.uploadStatusCode = 200

            // Queue second event — should be batched separately from event-1
            analytics.track(name: "event-2")
            self.waitUntil { session.dataUploadCount >= 2 }

            // Explicit flush to retry event-1
            Thread.sleep(forTimeInterval: 0.15) // past backoff
            self.flushAndWait(analytics)

            // Both events should be delivered (storage empty)
            XCTAssertFalse(analytics.storage.dataStore.hasData)
            // At least 3 uploads: event-1 fail, event-2 success, event-1 retry success
            XCTAssertGreaterThanOrEqual(session.dataUploadCount, 3)
        }

        private func flushAndWait(_ analytics: Analytics) {
            let done = XCTestExpectation(description: "flush completed")
            analytics.flush {
                done.fulfill()
            }
            wait(for: [done], timeout: 5.0)
        }

        private func waitUntil(timeout: TimeInterval = 5.0, condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
    }

#endif
