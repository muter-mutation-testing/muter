@testable import muterCore
import XCTest

final class CreateMutatedProjectDirectoryURLTests: MuterTestCase {
    private var state = MutationTestState()

    private let sut = CreateMutatedProjectDirectoryURL()

    func test_whenItsAbleToCreateATempDirectory() async throws {
        state.projectDirectoryURL = URL(string: "/tmp/some/projectName")!

        let result = try await sut.run(with: state)

        XCTAssertEqual(
            result,
            [.tempDirectoryUrlCreated(URL(fileURLWithPath: "/tmp/some/projectName_mutated"))]
        )
    }

    func test_usesTheChosenDirectory() async throws {
        state.projectDirectoryURL = URL(fileURLWithPath: "/tmp/some/projectName")
        state.runOptions = .make(mutatedProjectDirectory: URL(fileURLWithPath: "/tmp/runs/run1"))
        fileManager.fileExistsToReturn = [true]

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [.tempDirectoryUrlCreated(URL(fileURLWithPath: "/tmp/runs/run1"))])
        XCTAssertEqual(fileManager.methodCalls, ["fileExists(atPath:)"])
    }

    func test_refusesADirectoryInsideTheProject() async throws {
        state.projectDirectoryURL = URL(fileURLWithPath: "/tmp/some/projectName")
        state.runOptions = .make(mutatedProjectDirectory: URL(fileURLWithPath: "/tmp/some/projectName/run1"))

        try await assertThrowsMuterError(await sut.run(with: state)) { error in
            guard case let .literal(reason) = error else {
                XCTFail("Expected literal, got \(error)")
                return
            }

            XCTAssertTrue(reason.contains("inside the project"))
        }
    }

    func test_refusesTheProjectItself() async throws {
        state.projectDirectoryURL = URL(fileURLWithPath: "/tmp/some/projectName")
        state.runOptions = .make(mutatedProjectDirectory: URL(fileURLWithPath: "/tmp/some/projectName"))

        try await assertThrowsMuterError(await sut.run(with: state)) { error in
            guard case let .literal(reason) = error else {
                XCTFail("Expected literal, got \(error)")
                return
            }

            XCTAssertTrue(reason.contains("inside the project"))
        }
    }

    func test_refusesADirectoryWhoseParentIsMissing() async throws {
        state.projectDirectoryURL = URL(fileURLWithPath: "/tmp/some/projectName")
        state.runOptions = .make(mutatedProjectDirectory: URL(fileURLWithPath: "/tmp/missing/run1"))
        fileManager.fileExistsToReturn = [false]

        try await assertThrowsMuterError(await sut.run(with: state)) { error in
            guard case let .literal(reason) = error else {
                XCTFail("Expected literal, got \(error)")
                return
            }

            XCTAssertTrue(reason.contains("/tmp/missing"))
        }
    }
}
