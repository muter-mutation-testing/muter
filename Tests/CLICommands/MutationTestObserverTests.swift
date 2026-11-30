@testable import muterCore
import XCTest

final class MutationTestObserverTests: MuterTestCase {
    private var options = Run.Options.make()

    private lazy var sut = MutationTestObserver(runOptions: options)

    override func setUp() {
        super.setUp()

        fileManager.currentDirectoryPathToReturn = "/"
    }

    func test_writesLogsNextToTheChosenDirectory() {
        options = .make(mutatedProjectDirectory: URL(fileURLWithPath: "/tmp/runs/run1"))

        sut.start()

        XCTAssertEqual(fileManager.methodCalls.first, "createDirectory(atPath:withIntermediateDirectories:attributes:)")
        XCTAssertTrue(fileManager.paths.first?.hasPrefix("/tmp/runs/run1_muter_logs/") ?? false)
    }

    func test_writesLogsNextToTheChosenDirectoryAsTheCheckResolvedIt() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-observer-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root + "/other/sub", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        try FileManager.default.createSymbolicLink(atPath: root + "/alias", withDestinationPath: root + "/other/sub")
        let resolved = try XCTUnwrap(realpath(root, nil))
        defer { free(resolved) }
        options = .make(mutatedProjectDirectory: URL(fileURLWithPath: root + "/alias/../run1"))

        sut.start()

        let expected = String(cString: resolved) + "/other/run1_muter_logs/"
        XCTAssertTrue(fileManager.paths.first?.hasPrefix(expected) ?? false, "\(fileManager.paths)")
    }

    func test_writesLogsNextToTheProjectByDefault() {
        fileManager.currentDirectoryPathToReturn = "/tmp/some/projectName"

        sut.start()

        XCTAssertTrue(fileManager.paths.first?.hasPrefix("/tmp/some/projectName_muter_logs/") ?? false)
    }

    func test_flushesStdoutWhenUsingAnXcodeReporter() {
        options = .make(reportFormat: .xcode)

        sut.handleNewMutationTestOutcomeAvailable(notification: .make())

        XCTAssertTrue(flushStandardOut.flushHandlerWasCalled)
    }

    func test_doesntFlushStdoutWhenUsingAJsonReporter() {
        options = .make(reportFormat: .json)

        sut.handleNewMutationTestOutcomeAvailable(notification: .make())

        XCTAssertFalse(flushStandardOut.flushHandlerWasCalled)
    }

    func test_doesntFlushStdoutWhenUsingAPlainTextReporter() {
        options = .make(reportFormat: .plain)

        sut.handleNewMutationTestOutcomeAvailable(notification: .make())

        XCTAssertFalse(flushStandardOut.flushHandlerWasCalled)
    }

    func test_logFileNameUsingAPlainTextReporter() {
        options = .make(reportFormat: .plain)

        XCTAssertEqual(sut.logFileName(from: nil), "baseline run.log")
    }

    func test_logFileNameUsingAXcodeReporter() {
        options = .make(reportFormat: .xcode)

        let mutationPoint1 = MutationPoint(
            mutationOperatorId: .ror,
            filePath: "~/user/file.swift",
            position: .firstPosition
        )

        let mutationPoint2 = MutationPoint(
            mutationOperatorId: .removeSideEffects,
            filePath: "~/user/file2.swift",
            position: MutationPosition(utf8Offset: 2, line: 5, column: 6)
        )

        XCTAssertEqual(
            sut.logFileName(from: mutationPoint1),
            "RelationalOperatorReplacement @ file.swift-0-0.log"
        )

        XCTAssertEqual(
            sut.logFileName(from: mutationPoint2),
            "RemoveSideEffects @ file2.swift-5-6.log"
        )
    }
}

private extension Notification {
    static func make() -> Notification {
        Notification(
            name: .newMutationTestOutcomeAvailable,
            object: MutationTestOutcome.Mutation.make(
                testSuiteOutcome: .passed,
                point: .make(
                    mutationOperatorId: .ror,
                    filePath: "some/path",
                    position: .firstPosition
                ),
                snapshot: .null
            ),
            userInfo: nil
        )
    }
}
