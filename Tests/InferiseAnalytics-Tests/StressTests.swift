//
//  StressTests.swift
//  InferiseAnalytics-Tests
//
//  Created by Brandon Sneed on 11/4/21.
//

#if !os(Linux) && !os(tvOS) && !os(watchOS) && !os(visionOS) && !os(Windows)

    import XCTest
    @testable import InferiseAnalytics

    /// Concurrency and storage stress tests.
    ///
    /// Runs fast smoke-sized concurrent workloads by default so `swift test` finishes
    /// in seconds; set `RUN_STRESS_TESTS=1` (or run `make test-stress`) for the full
    /// 500k-event soak suite.
    final class StressTests: XCTestCase {
        private var isFullStressRun: Bool {
            ProcessInfo.processInfo.environment["RUN_STRESS_TESTS"] == "1"
        }

        override func setUpWithError() throws {
            RestrictedHTTPSession.reset()
        }

        override func tearDownWithError() throws {
            DirectoryStore.fileValidator = nil
        }

        /// Verifies concurrent writes across multiple queues into disk storage produce valid JSON batches.
        func testDirectoryStorageStress2() {
            let analytics = self.makeDiskStressAnalytics()
            let queueCount = self.isFullStressRun ? 30 : 10
            let totalEvents = self.isFullStressRun ? 500_000 : 5000

            let queues = (0..<queueCount).map { index in
                DispatchQueue(label: "write queue \(index)", attributes: .concurrent)
            }

            let group = DispatchGroup()
            for _ in 0..<totalEvents {
                let queue = queues[Int.random(in: 0..<queueCount)]
                group.enter()
                queue.async {
                    analytics.track(name: "dummy event")
                    group.leave()
                }
            }
            group.wait()

            for queue in queues {
                queue.sync(flags: .barrier) {}
            }

            self.drainUnsentEvents(analytics: analytics, timeout: self.isFullStressRun ? 180 : 15)
            analytics.purgeStorage()
        }

        /// Verifies interleaved multi-queue writes and flushes against disk storage.
        func testDirectoryStorageStress() {
            let analytics = self.makeDiskStressAnalytics()
            let eventsPerQueue = self.isFullStressRun ? 10000 : 1000
            self.runConcurrentWriteAndFlush(
                analytics: analytics,
                queueCount: 4,
                eventsPerQueue: eventsPerQueue,
                concurrentQueues: true
            )
            self.flushAndWait(analytics: analytics)
            analytics.purgeStorage()
        }

        /// Verifies interleaved multi-queue writes and flushes against in-memory storage.
        func testMemoryStorageStress() {
            let analytics = Analytics(
                configuration: Configuration(writeKey: uniqueWriteKey("stressTestMemory"))
                    .storageMode(.memory(30000))
                    .errorHandler { error in
                        XCTFail("Storage Error: \(error)")
                    }
                    .httpSession(RestrictedHTTPSession())
            )
            analytics.storage.hardReset(doYouKnowHowToUseThis: true)
            waitUntilStarted(analytics: analytics)

            let eventsPerQueue = self.isFullStressRun ? 10000 : 1000
            self.runConcurrentWriteAndFlush(
                analytics: analytics,
                queueCount: 2,
                eventsPerQueue: eventsPerQueue,
                concurrentQueues: false
            )
            self.flushAndWait(analytics: analytics)
        }

        // MARK: - Helpers

        private func makeDiskStressAnalytics() -> Analytics {
            let analytics = Analytics(
                configuration: Configuration(writeKey: uniqueWriteKey())
                    .errorHandler { error in
                        XCTFail("Storage Error: \(error)")
                    }
                    .httpSession(RestrictedHTTPSession())
            )
            analytics.purgeStorage()
            analytics.storage.hardReset(doYouKnowHowToUseThis: true)

            DirectoryStore.fileValidator = { url in
                do {
                    if FileManager.default.fileExists(atPath: url.path) == false {
                        XCTFail("File doesn't exist when it should! \(url)")
                        return
                    }
                    let eventBundle = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
                    XCTAssertNotNil(eventBundle, "The event bundle parsed out to null. \(url)")
                } catch {
                    XCTFail("Unable to parse JSON bundle; It must be corrupt! \(error), \(url)")
                }
            }

            waitUntilStarted(analytics: analytics)
            return analytics
        }

        private func runConcurrentWriteAndFlush(
            analytics: Analytics,
            queueCount: Int,
            eventsPerQueue: Int,
            concurrentQueues: Bool
        ) {
            let writersGroup = DispatchGroup()
            let attributes: DispatchQueue.Attributes = concurrentQueues ? .concurrent : []
            for queueIndex in 1...queueCount {
                let writeQueue = DispatchQueue(label: "write queue \(queueIndex)", attributes: attributes)
                writersGroup.enter()
                writeQueue.async {
                    for eventIndex in 0..<eventsPerQueue {
                        analytics.track(name: "write queue \(queueIndex): \(eventIndex)")
                    }
                    writersGroup.leave()
                }
            }

            @Atomic var writersDone = false
            writersGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                _writersDone.set(true)
            }

            let flushDone = XCTestExpectation(description: "periodic flushes complete")
            let flushQueue = DispatchQueue(label: "flush queue")
            flushQueue.async {
                while !writersDone {
                    Thread.sleep(forTimeInterval: 0.02)
                    analytics.flush()
                }
                flushDone.fulfill()
            }

            wait(for: [flushDone], timeout: self.isFullStressRun ? 120 : 20)
        }

        private func drainUnsentEvents(analytics: Analytics, timeout: TimeInterval) {
            let deadline = Date(timeIntervalSinceNow: timeout)
            analytics.flush()
            while analytics.hasUnsentEvents && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            XCTAssertFalse(analytics.hasUnsentEvents, "Unsent events remained after \(timeout)s")
        }

        private func flushAndWait(analytics: Analytics) {
            let done = XCTestExpectation(description: "final flush completed")
            analytics.flush {
                done.fulfill()
            }
            wait(for: [done], timeout: 15.0)
        }
    }

#endif
