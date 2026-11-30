@testable import muterCore
import TestingExtensions
import XCTest

final class MutationTestHandlerTests: MuterTestCase {
    private let stepSpy1 = MutationStepSpy()
    private let stepSpy2 = MutationStepSpy()
    private let stepSpy3 = MutationStepSpy()
    private let state = MutationTestState()

    private lazy var sut = MutationTestHandler(
        steps: [stepSpy1, stepSpy2, stepSpy3],
        state: state
    )

    func test_whenThereAreNoFailuresInAnyOfItSteps() async throws {
        givenThereAreNoFailuresInAnyOfItSteps()

        let expectedState = state

        try await sut.run()

        let assertThatRunsAllItsSteps = {
            XCTAssertEqual(self.stepSpy1.methodCalls, ["run(with:)"])
            XCTAssertEqual(self.stepSpy2.methodCalls, ["run(with:)"])
            XCTAssertEqual(self.stepSpy3.methodCalls, ["run(with:)"])
        }

        let assertThatSharesTheSameStateAcrossAllOfTheSteps = {
            XCTAssertTrue(self.stepSpy1.states.first === expectedState)
            XCTAssertTrue(self.stepSpy2.states.first === expectedState)
            XCTAssertTrue(self.stepSpy3.states.first === expectedState)
        }

        let assertThatReturnsSuccess = {
            XCTAssertEqual(expectedState.mutatedProjectDirectoryURL, URL(string: "/lol/son")!)
            XCTAssertEqual(expectedState.projectDirectoryURL, URL(string: "/lol")!)
        }

        assertThatRunsAllItsSteps()
        assertThatSharesTheSameStateAcrossAllOfTheSteps()
        assertThatReturnsSuccess()
    }

    private func givenThereAreNoFailuresInAnyOfItSteps() {
        stepSpy1.resultToReturn = .success([.tempDirectoryUrlCreated(URL(string: "/lol/son")!)])
        stepSpy2.resultToReturn = .success([.projectDirectoryUrlDiscovered(URL(string: "/lol")!)])
        stepSpy3.resultToReturn = .success([])
    }

    func test_whenThereIsAFailureInOneOfItsSteps() async throws {
        givenThereIsAFailureInOneOfItsSteps()

        try await assertThrowsMuterError(
            await sut.run()
        ) { error in
            guard case let .configurationParsingError(reason) = error else {
                XCTFail("Expected configurationParsingError, got \(error)")
                return
            }

            XCTAssertFalse(reason.isEmpty)
        }

        let assertThatWontRunAnySubsequentStepsAfterTheFailingStep = {
            XCTAssertEqual(self.stepSpy1.methodCalls, ["run(with:)"])
            XCTAssertEqual(self.stepSpy2.methodCalls, ["run(with:)"])
            XCTAssertTrue(self.stepSpy3.methodCalls.isEmpty)
        }

        let assertThatWontShareTheStateWithAnySubsequentStepsAfterTheFailingStep = {
            XCTAssertTrue(self.stepSpy1.states.first === self.state)
            XCTAssertTrue(self.stepSpy2.states.first === self.state)
            XCTAssertTrue(self.stepSpy3.states.isEmpty)
        }

        assertThatWontRunAnySubsequentStepsAfterTheFailingStep()
        assertThatWontShareTheStateWithAnySubsequentStepsAfterTheFailingStep()
    }

    private func givenThereIsAFailureInOneOfItsSteps() {
        stepSpy1.resultToReturn = .success([])
        stepSpy2.resultToReturn = .failure(.configurationParsingError(reason: "some reason"))
        stepSpy3.resultToReturn = .success([])
    }

    func test_refusesAChosenFolderInsideTheProjectBeforeLoggingOrRunningAnyStep() async throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-handler-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: project) }
        fileManager.currentDirectoryPathToReturn = project
        sut = MutationTestHandler(
            options: .make(mutatedProjectDirectory: URL(fileURLWithPath: project + "/run1")),
            steps: [stepSpy1],
            state: state
        )

        try await assertThrowsMuterError(await sut.run()) { error in
            guard case let .literal(reason) = error else {
                XCTFail("Expected literal, got \(error)")
                return
            }

            XCTAssertTrue(reason.contains("inside the project"))
        }

        XCTAssertEqual(fileManager.methodCalls, [])
        XCTAssertTrue(stepSpy1.methodCalls.isEmpty)
    }

    func test_runsWithAChosenFolderOutsideTheProject() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-handler-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root + "/demo", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        fileManager.currentDirectoryPathToReturn = root + "/demo"
        stepSpy1.resultToReturn = .success([])
        sut = MutationTestHandler(
            options: .make(mutatedProjectDirectory: URL(fileURLWithPath: root + "/run1")),
            steps: [stepSpy1],
            state: state
        )

        try await sut.run()

        XCTAssertEqual(stepSpy1.methodCalls, ["run(with:)"])
    }

    func test_allSteps() {
        sut = MutationTestHandler(options: .make())

        XCTAssertEqual(sut.steps.count, 13)

        XCTAssertTypeEqual(sut.steps[safe: 0], UpdateCheck.self)
        XCTAssertTypeEqual(sut.steps[safe: 1], LoadConfiguration.self)
        XCTAssertTypeEqual(sut.steps[safe: 2], CreateMutatedProjectDirectoryURL.self)
        XCTAssertTypeEqual(sut.steps[safe: 3], PreviousRunCleanUp.self)
        XCTAssertTypeEqual(sut.steps[safe: 4], CopyProjectToTempDirectory.self)
        XCTAssertTypeEqual(sut.steps[safe: 5], DiscoverProjectCoverage.self)
        XCTAssertTypeEqual(sut.steps[safe: 6], DiscoverSourceFiles.self)
        XCTAssertTypeEqual(sut.steps[safe: 7], LoadSymbolIndex.self)
        XCTAssertTypeEqual(sut.steps[safe: 8], DiscoverMutationPoints.self)
        XCTAssertTypeEqual(sut.steps[safe: 9], GenerateSwapFilePaths.self)
        XCTAssertTypeEqual(sut.steps[safe: 10], ApplySchemata.self)
        XCTAssertTypeEqual(sut.steps[safe: 11], BuildForTesting.self)
        XCTAssertTypeEqual(sut.steps[safe: 12], PerformMutationTesting.self)
    }

    func test_steps_whenSkipsCoverage() {
        sut = MutationTestHandler(options: .make(skipCoverage: true))

        assertStepsDoesNotContain(sut.steps, DiscoverProjectCoverage.self)
        // The index store comes from the coverage build.
        assertStepsDoesNotContain(sut.steps, LoadSymbolIndex.self)
    }

    func test_steps_whenSkipUpdateCheck() {
        sut = MutationTestHandler(options: .make(skipUpdateCheck: true))

        assertStepsDoesNotContain(sut.steps, UpdateCheck.self)
    }

    func test_steps_whenRunWithouMutating() throws {
        fileManager.fileContentsToReturn = MuterTestPlan.make().toData

        sut = MutationTestHandler(
            options: .make(
                testPlanURL: URL(fileURLWithPath: "/path/to/testplan")
            )
        )

        XCTAssertEqual(sut.steps.count, 6)
        XCTAssertTypeEqual(sut.steps[safe: 0], UpdateCheck.self)
        XCTAssertTypeEqual(sut.steps[safe: 1], LoadConfiguration.self)
        XCTAssertTypeEqual(sut.steps[safe: 2], LoadMuterTestPlan.self)
        XCTAssertTypeEqual(sut.steps[safe: 3], BuildForTesting.self)
        XCTAssertTypeEqual(sut.steps[safe: 4], ProjectMappings.self)
        XCTAssertTypeEqual(sut.steps[safe: 5], PerformMutationTesting.self)
    }

    func test_steps_whenMutateWithoutRunning() {
        sut = MutationTestHandler(
            options: .make(
                createTestPlan: true
            )
        )

        XCTAssertEqual(sut.steps.count, 11)
        XCTAssertTypeEqual(sut.steps[safe: 0], UpdateCheck.self)
        XCTAssertTypeEqual(sut.steps[safe: 1], LoadConfiguration.self)
        XCTAssertTypeEqual(sut.steps[safe: 2], CreateMutatedProjectDirectoryURL.self)
        XCTAssertTypeEqual(sut.steps[safe: 3], PreviousRunCleanUp.self)
        XCTAssertTypeEqual(sut.steps[safe: 4], CopyProjectToTempDirectory.self)
        XCTAssertTypeEqual(sut.steps[safe: 5], DiscoverProjectCoverage.self)
        XCTAssertTypeEqual(sut.steps[safe: 6], DiscoverSourceFiles.self)
        XCTAssertTypeEqual(sut.steps[safe: 7], LoadSymbolIndex.self)
        XCTAssertTypeEqual(sut.steps[safe: 8], DiscoverMutationPoints.self)
        XCTAssertTypeEqual(sut.steps[safe: 9], ApplySchemata.self)
        XCTAssertTypeEqual(sut.steps[safe: 10], CreateMuterTestPlan.self)
    }

    private func assertStepsDoesNotContain(
        _ steps: [MutationStep],
        _ step: MutationStep.Type,
        file: StaticString = #file,
        line: UInt = #line
    ) {
        XCTAssertFalse(
            steps.contains { type(of: $0) == step },
            file: file,
            line: line
        )
    }
}
