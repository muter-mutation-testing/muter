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

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [.tempDirectoryUrlCreated(URL(fileURLWithPath: "/tmp/runs/run1"))])
        XCTAssertEqual(fileManager.methodCalls, [])
    }
}

/// These use real folders, because the check resolves symbolic links on disk.
final class MutatedProjectDirectoryValidationTests: XCTestCase {
    private var root = ""

    override func setUpWithError() throws {
        try super.setUpWithError()
        // Left unresolved on purpose: on macOS the temporary folder is under /var, a link to /private/var.
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-validation-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root + "/demo", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: root)
        try super.tearDownWithError()
    }

    func test_acceptsAFolderNextToTheProject() throws {
        XCTAssertNoThrow(try validate(root + "/run1", project: root + "/demo"))
    }

    func test_refusesAFolderInsideTheProject() {
        assertRefused(root + "/demo/run1", project: root + "/demo", saying: "inside the project")
    }

    func test_refusesTheProjectItself() {
        assertRefused(root + "/demo", project: root + "/demo", saying: "inside the project")
    }

    func test_refusesAFolderWhoseParentIsMissing() {
        assertRefused(root + "/missing/run1", project: root + "/demo", saying: root + "/missing")
    }

    func test_refusesAFolderWhoseWorkerPathWouldBeTheProject() throws {
        try FileManager.default.createDirectory(atPath: root + "/demo_worker1", withIntermediateDirectories: true)

        assertRefused(root + "/demo", project: root + "/demo_worker1", saying: "_worker")
    }

    func test_refusesAFolderWhoseLogsPathWouldBeTheProject() throws {
        try FileManager.default.createDirectory(atPath: root + "/demo_muter_logs", withIntermediateDirectories: true)

        assertRefused(root + "/demo", project: root + "/demo_muter_logs", saying: "_muter_logs")
    }

    func test_refusesAFolderInsideTheProjectThroughASymbolicLink() throws {
        try FileManager.default.createSymbolicLink(atPath: root + "/alias", withDestinationPath: root + "/demo")

        assertRefused(root + "/alias/run1", project: root + "/demo", saying: "inside the project")
    }

    func test_refusesAFolderInsideTheProjectWhenOnlyOnePathGoesThroughALinkedParent() throws {
        // realpath, not resolvingSymlinksInPath, which drops /private and so gives back /var.
        let resolved = try XCTUnwrap(realpath(root, nil))
        defer { free(resolved) }
        let resolvedRoot = String(cString: resolved)
        try XCTSkipIf(resolvedRoot == root, "The temporary folder is not behind a link here")

        assertRefused(resolvedRoot + "/demo/run1", project: root + "/demo", saying: "inside the project")
        assertRefused(root + "/demo/run1", project: resolvedRoot + "/demo", saying: "inside the project")
    }

    func test_refusesAFolderWhoseWorkerPathWouldBeTheProjectInAnotherCase() throws {
        try FileManager.default.createDirectory(atPath: root + "/Demo_worker1", withIntermediateDirectories: true)

        assertRefused(root + "/demo", project: root + "/Demo_worker1", saying: "_worker")
    }

    private func validate(_ chosen: String, project: String) throws {
        try CreateMutatedProjectDirectoryURL.validate(URL(fileURLWithPath: chosen), projectPath: project)
    }

    private func assertRefused(
        _ chosen: String,
        project: String,
        saying expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try validate(chosen, project: project), file: file, line: line) { error in
            guard case let MuterError.literal(reason) = error else {
                XCTFail("Expected literal, got \(error)", file: file, line: line)
                return
            }

            XCTAssertTrue(reason.contains(expected), reason, file: file, line: line)
        }
    }
}
