@testable import muterCore
import XCTest

final class OperatorTests: XCTestCase {
    func test_helpNamesTheAvailableOperators() {
        let help = Operator.helpMessage(columns: 200)

        XCTAssertTrue(help.contains("Available operators are: "), help)
    }

    func test_eachExampleHeadingSaysWhatItMutates() {
        let documentation = MutationOperator.Id.allCases.map(\.documentation).joined()

        XCTAssertTrue(documentation.contains("Mutating a ternary expression"), documentation)
        XCTAssertFalse(documentation.contains("Mutation a "), documentation)
    }
}
