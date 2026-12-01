#if os(Linux)
import Glibc
#else
import Darwin.C
#endif
@testable import muterCore
import XCTest

final class LockProjectTests: MuterTestCase {
    private var state = MutationTestState()
    private let sut = LockProject()
    private var project: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        project = FileManager.default.temporaryDirectory
            .appendingPathComponent("LockProjectTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        state.projectDirectoryURL = project
    }

    override func tearDownWithError() throws {
        sut.release()
        try? FileManager.default.removeItem(at: project)
        try super.tearDownWithError()
    }

    func test_anotherRunHoldsTheProject_stops() async throws {
        let otherRun = open(project.path, O_RDONLY)
        defer { close(otherRun) }
        XCTAssertEqual(flock(otherRun, LOCK_EX | LOCK_NB), 0)

        try await assertThrowsMuterError(
            await sut.run(with: state)
        ) { error in
            XCTAssertEqual(error, .projectInUse(path: project.path))
        }
        XCTAssertNil(sut.descriptor)
    }

    func test_holdsTheProjectAfterTheStep() async throws {
        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [])
        let secondRun = open(project.path, O_RDONLY)
        defer { close(secondRun) }
        XCTAssertNotEqual(flock(secondRun, LOCK_EX | LOCK_NB), 0)
    }

    func test_keepsTheLockOutOfChildProcesses() async throws {
        _ = try await sut.run(with: state)

        let descriptor = try XCTUnwrap(sut.descriptor)
        XCTAssertNotEqual(fcntl(descriptor, F_GETFD) & FD_CLOEXEC, 0)
    }

    func test_runsAgainInTheSameProcess_keepsItsLock() async throws {
        _ = try await sut.run(with: state)
        let first = sut.descriptor

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [])
        XCTAssertEqual(sut.descriptor, first)
    }

    func test_release_letsAnotherRunTakeTheLock() async throws {
        _ = try await sut.run(with: state)

        sut.release()

        let secondRun = open(project.path, O_RDONLY)
        defer { close(secondRun) }
        XCTAssertEqual(flock(secondRun, LOCK_EX | LOCK_NB), 0)
    }

    func test_projectThatCannotBeOpened_goesAheadWithoutTheLock() async throws {
        state.projectDirectoryURL = project.appendingPathComponent("missing")

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [])
        XCTAssertNil(sut.descriptor)
    }
}
