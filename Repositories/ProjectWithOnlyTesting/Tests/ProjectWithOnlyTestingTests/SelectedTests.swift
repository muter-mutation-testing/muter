@testable import ProjectWithOnlyTesting
import XCTest

final class SelectedTests: XCTestCase {
    func testIsPositive() {
        XCTAssertTrue(isPositive(1))
        XCTAssertFalse(isPositive(0))
    }
}
