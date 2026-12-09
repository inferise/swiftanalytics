import XCTest
@testable import InferiseAnalytics

class RetryTypesTests: XCTestCase {
    func testPipelineStateValues() {
        let ready = PipelineState.ready
        let rateLimited = PipelineState.rateLimited
        XCTAssertNotEqual(ready, rateLimited)
    }
}
