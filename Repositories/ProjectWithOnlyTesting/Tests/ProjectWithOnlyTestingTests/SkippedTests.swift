import XCTest

final class SkippedTests: XCTestCase {
    func testLeftOutByOnlyTesting() {
        XCTAssertTrue(true)
    }
}
