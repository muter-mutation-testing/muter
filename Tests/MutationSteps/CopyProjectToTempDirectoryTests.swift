@testable import muterCore
import XCTest

enum TestingError: String, Error {
    case stub
}

final class CopyProjectToTempDirectoryTests: MuterTestCase {
    private let state = MutationTestState()

    private lazy var sut = CopyProjectToTempDirectory()

    /// Real on-disk source tree for the happy-path test. The production
    /// code walks the source with `FileManager.default.enumerator`, so the
    /// source must actually exist; the destination side still goes through
    /// the injected `FileManagerSpy`, which records intent without touching
    /// disk.
    private var sourceRoot: URL?

    override func tearDownWithError() throws {
        try super.tearDownWithError()

        if let sourceRoot {
            try? FileManager.default.removeItem(at: sourceRoot)
        }
    }

    func test_whenItsAbleToCopyAProjectIntoATempDirectory() async throws {
        let source = try makeSourceTree()
        let destination = URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true
        )
        .appendingPathComponent("muter-copy-dest-\(UUID().uuidString)")

        state.projectDirectoryURL = source
        state.mutatedProjectDirectoryURL = destination

        _ = try await sut.run(with: state)

        let copiedSources = fileManager.copyPaths.map(\.source)
        let copiedDests = fileManager.copyPaths.map(\.dest)
        let createdDirs = fileManager.paths

        // The whole point of the filtered copy: build artifacts and
        // bookkeeping never make it into the sandbox.
        let excludedFragments = [
            "/.build/",
            "/.swiftpm/",
            "/build/",
            "/DerivedData/",
            "/.git/",
        ]
        for path in copiedSources + createdDirs {
            for fragment in excludedFragments {
                XCTAssertFalse(
                    path.contains(fragment),
                    "Excluded artifact leaked into the copy: \(path)"
                )
            }
        }

        // Everything else is reproduced under the mutated directory.
        XCTAssertTrue(
            copiedSources.contains { $0.hasSuffix("/Package.swift") },
            "Expected top-level Package.swift to be copied, got \(copiedSources)"
        )
        XCTAssertTrue(
            copiedSources.contains { $0.hasSuffix("/Sources/main.swift") },
            "Expected nested Sources/main.swift to be copied, got \(copiedSources)"
        )
        XCTAssertTrue(
            copiedDests.allSatisfy { $0.hasPrefix(destination.path) },
            "Every copied file must land under the mutated directory, got \(copiedDests)"
        )
        XCTAssertEqual(
            copiedDests.first { $0.hasSuffix("/Sources/main.swift") },
            destination.appendingPathComponent("Sources/main.swift").path
        )
        XCTAssertTrue(
            createdDirs.contains(destination.path),
            "Mutated root directory must be created, got \(createdDirs)"
        )
    }

    func test_copyProceedsOnlyPastMissingFiles() {
        let missing: [Error] = [
            NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileNoSuchFile.rawValue),
            NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadNoSuchFile.rawValue),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)),
            NSError(
                domain: NSCocoaErrorDomain,
                code: CocoaError.fileWriteUnknown.rawValue,
                userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))]
            ),
        ]
        let fatal: [Error] = [
            NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadNoPermission.rawValue),
            NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue),
            NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
            TestingError.stub,
        ]

        for error in missing {
            XCTAssertTrue(CopyProjectToTempDirectory.isNoSuchFile(error), "should skip \(error)")
        }
        for error in fatal {
            XCTAssertFalse(CopyProjectToTempDirectory.isNoSuchFile(error), "should stop on \(error)")
        }
    }

    /// The error that Foundation really throws for a missing file, on this system.
    func test_aMissingFileIsNoSuchFile() {
        let missing = NSTemporaryDirectory() + "muter-missing-\(UUID().uuidString)"

        XCTAssertThrowsError(try FileManager.default.copyItem(atPath: missing, toPath: missing + "-copy")) {
            XCTAssertTrue(CopyProjectToTempDirectory.isNoSuchFile($0), "\($0)")
        }
    }

    func test_whenAFileCannotBeRead_thenTheCopyStops() async throws {
        state.projectDirectoryURL = try makeSourceTree()
        state.mutatedProjectDirectoryURL = URL(string: "/tmp/projectName")!
        fileManager.copyErrors = ["/Package.swift": NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))]

        try await assertThrowsMuterError(await sut.run(with: state)) { error in
            guard case .projectCopyFailed = error else {
                return XCTFail("Expected projectCopyFailed, got \(error)")
            }
        }
    }

    func test_whenItsUnableToCopyAProjectIntoATempDirectory() async throws {
        fileManager.errorToThrow = TestingError.stub
        state.projectDirectoryURL = URL(string: "/some/projectName")!
        state.mutatedProjectDirectoryURL = URL(string: "/tmp/projectName")!

        try await assertThrowsMuterError(
            await sut.run(with: state)
        ) { error in
            guard case let .projectCopyFailed(reason) = error else {
                XCTFail("Expected projectCopyFailed, got \(error)")
                return
            }

            XCTAssertFalse(reason.isEmpty)
        }
    }

    func test_whenFilesVanishDuringTheCopy_thenItReportsThemAndFinishes() async throws {
        // The filtered copy needs a real source tree to walk.
        state.projectDirectoryURL = try makeSourceTree()
        state.mutatedProjectDirectoryURL = URL(string: "/tmp/projectName")!
        fileManager.copyErrors = ["/Package.swift": NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))]
        var reported: [String]?
        let token = notificationCenter.addObserver(
            forName: .projectCopySkippedVanishedFiles, object: nil, queue: nil
        ) { reported = $0.object as? [String] }
        defer { notificationCenter.removeObserver(token) }

        _ = try await sut.run(with: state)

        XCTAssertEqual(reported?.count, 1)
        XCTAssertEqual(reported?.first?.hasSuffix("/Package.swift"), true)
        XCTAssertTrue(fileManager.copyPaths.contains { $0.source.hasSuffix("/Sources/main.swift") })
    }

    func test_whenNoFileVanishes_thenNothingIsReported() async throws {
        state.projectDirectoryURL = URL(string: "/some/projectName")!
        state.mutatedProjectDirectoryURL = URL(string: "/tmp/projectName")!
        var reported = false
        let token = notificationCenter.addObserver(
            forName: .projectCopySkippedVanishedFiles, object: nil, queue: nil
        ) { _ in reported = true }
        defer { notificationCenter.removeObserver(token) }

        _ = try await sut.run(with: state)

        XCTAssertFalse(reported)
    }

    /// Lays down a minimal SwiftPM-shaped project containing the
    /// directories the copy step must skip plus the files it must keep.
    private func makeSourceTree() throws -> URL {
        let manager = FileManager.default
        let root = URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true
        )
        .appendingPathComponent("muter-copy-src-\(UUID().uuidString)")
        sourceRoot = root

        let files = [
            "Package.swift",
            "Sources/main.swift",
            ".build/junk.pcm",
            ".swiftpm/xcode/state",
            "build/output.o",
            "DerivedData/index",
            ".git/config",
        ]

        for file in files {
            let fileURL = root.appendingPathComponent(file)
            try manager.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            manager.createFile(atPath: fileURL.path, contents: Data())
        }

        return root
    }
}
