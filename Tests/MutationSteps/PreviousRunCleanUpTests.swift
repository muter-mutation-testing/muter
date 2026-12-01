#if os(Linux)
import Glibc
#else
import Darwin.C
#endif
@testable import muterCore
import XCTest

enum RemoveTempDirectorySpecError: String, Error {
    case stub
}

final class PreviousRunCleanUpTests: MuterTestCase {
    private var state = MutationTestState()
    private lazy var sut = PreviousRunCleanUp()

    func test_removeTempDirectorySucceeds() async throws {
        fileManager.fileExistsToReturn = [true]
        state.mutatedProjectDirectoryURL = URL(fileURLWithPath: "/some/projectName_mutated")

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [])
        XCTAssertEqual(fileManager.paths, ["/some/projectName_mutated"])
        XCTAssertEqual(fileManager.methodCalls, ["fileExists(atPath:)", "removeItem(atPath:)"])
    }

    func test_failsToRemoveTempDirectory() async throws {
        fileManager.errorToThrow = RemoveTempDirectorySpecError.stub
        fileManager.fileExistsToReturn = [true]

        state.mutatedProjectDirectoryURL = URL(fileURLWithPath: "/some/projectName_mutated")

        try await assertThrowsMuterError(
            await sut.run(with: state)
        ) { error in
            guard case let .removeProjectFromPreviousRunFailed(reason) = error else {
                XCTFail("Expected removeProjectFromPreviousRunFailed, got \(error)")
                return
            }

            XCTAssertFalse(reason.isEmpty)
        }
    }

    func test_skipStep() async throws {
        fileManager.errorToThrow = RemoveTempDirectorySpecError.stub
        fileManager.fileExistsToReturn = [false]

        state.mutatedProjectDirectoryURL = URL(fileURLWithPath: "/some/projectName_mutated")

        let result = try await sut.run(with: state)

        XCTAssertEqual(result, [])
    }

    func test_anotherRunHoldsTheProject_stopsWithoutRemovingTheCopy() async throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviousRunCleanUpTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }
        let otherRun = open(project.path, O_RDONLY)
        defer { close(otherRun) }
        XCTAssertEqual(flock(otherRun, LOCK_EX | LOCK_NB), 0)

        fileManager.fileExistsToReturn = [true]
        state.projectDirectoryURL = project
        state.mutatedProjectDirectoryURL = URL(fileURLWithPath: project.path + "_mutated")

        try await assertThrowsMuterError(
            await sut.run(with: state)
        ) { error in
            XCTAssertEqual(error, .mutatedProjectInUse(path: project.path + "_mutated"))
        }
        XCTAssertFalse(fileManager.methodCalls.contains("removeItem(atPath:)"))
    }

    func test_holdsTheProjectUntilMuterExits() async throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviousRunCleanUpTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }

        fileManager.fileExistsToReturn = [false]
        state.projectDirectoryURL = project

        _ = try await sut.run(with: state)

        let secondRun = open(project.path, O_RDONLY)
        defer { close(secondRun) }
        XCTAssertNotEqual(flock(secondRun, LOCK_EX | LOCK_NB), 0)
    }

    func test_keepsTheLockOutOfChildProcesses() async throws {
        let project = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviousRunCleanUpTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: project) }

        fileManager.fileExistsToReturn = [false]
        state.projectDirectoryURL = project

        _ = try await sut.run(with: state)

        var folder = stat()
        XCTAssertEqual(stat(project.path, &folder), 0)
        let openDescriptors = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").compactMap(Int32.init)
        let descriptorsOnTheProject = openDescriptors.filter { descriptor in
            var info = stat()
            return fstat(descriptor, &info) == 0 && info.st_dev == folder.st_dev && info.st_ino == folder.st_ino
        }

        XCTAssertFalse(descriptorsOnTheProject.isEmpty)
        for descriptor in descriptorsOnTheProject {
            XCTAssertNotEqual(fcntl(descriptor, F_GETFD) & FD_CLOEXEC, 0)
        }
    }
}
