@testable import muterCore
import TestingExtensions
import XCTest

final class SwiftCoverageTests: MuterTestCase {
    private let sut = SwiftCoverage()

    private var coverageThreshold: Double = 0
    private lazy var muterConfiguration = MuterConfiguration(
        executable: "/path/to/swift",
        arguments: [],
        coverageThreshold: coverageThreshold
    )

    func test_runWithCoverageEnable() {
        _ = sut.run(with: muterConfiguration)

        XCTAssertEqual(
            process.executableURL?.path,
            "/path/to/swift"
        )

        XCTAssertEqual(
            process.arguments, [
                "--enable-code-coverage",
                "--enable-index-store",
            ]
        )
    }

    func test_indexStore_isInTheBinaryFolder() {
        XCTAssertEqual(
            SwiftCoverage.indexStorePath(binaryPath: "/project/.build/out/Products/Debug"),
            "/project/.build/out/Products/Debug/index/store"
        )
    }

    func test_testBinariesWithoutBundle_whenTheBuildWritesAnXCTestExecutable() {
        process.stdoutToBeReturned = "/build/AppPackageTests.xctest\n"

        XCTAssertEqual(sut.testBinariesWithoutBundle(at: "/build"), ["/build/AppPackageTests.xctest"])
    }

    func test_testBinariesWithoutBundle_whenTheBuildWritesALibraryForEachTestTarget() {
        process.stdoutToBeReturned = ""
        process.stdoutToBeReturned = "/build/CoreTests-test-runner\n/build/AppTests-test-runner\n"

        let binaries = sut.testBinariesWithoutBundle(at: "/build")

        XCTAssertEqual(process.arguments, ["/build", "-name", "*-test-runner"])
        XCTAssertEqual(binaries, ["/build/AppTests.so", "/build/CoreTests.so"])
        XCTAssertEqual(sut.llvmCovObjects(binaries), ["/build/AppTests.so", "-object", "/build/CoreTests.so"])
    }

    func test_testBinariesWithoutBundle_whenTheBuildHasNoTests() {
        XCTAssertEqual(sut.testBinariesWithoutBundle(at: "/build"), [])
        XCTAssertEqual(sut.llvmCovObjects([]), [])
    }

    func test_whenTheTestCommandSetsTheIndexStore_thenMuterKeepsIt() {
        let configuration = MuterConfiguration(executable: "/path/to/swift", arguments: ["test", "--disable-index-store"])

        XCTAssertEqual(configuration.enableCoverageArguments, ["test", "--disable-index-store", "--enable-code-coverage"])
    }

    func test_whenCoverageCommandSucceeds_thenFindBinaryPath() {
        process.stdoutToBeReturned = "something"

        _ = sut.run(with: muterConfiguration)

        XCTAssertEqual(process.arguments, ["--show-codecov-path"])
    }

    func test_buildDirectory_followsTheArgumentsOfTheTestCommand() {
        let configuration = MuterConfiguration(
            executable: "/path/to/swift",
            arguments: ["test", "--package-path", "Packages/Core", "--scratch-path", "/custom/build"]
        )
        process.stdoutToBeReturned = "/custom/build/arm64-apple-macosx/debug/codecov/Core.json\n"

        let buildDirectory = sut.buildDirectory(configuration)

        XCTAssertEqual(process.executableURL?.path, "/path/to/swift")
        XCTAssertEqual(
            process.arguments,
            ["test", "--package-path", "Packages/Core", "--scratch-path", "/custom/build", "--show-codecov-path"]
        )
        XCTAssertEqual(buildDirectory, "/custom/build/arm64-apple-macosx/debug")
    }

    func test_buildDirectory_takesTheLastLineOfTheOutput() {
        process.stdoutToBeReturned = "Building for debugging...\n/p/.build/out/Products/Debug/codecov/Core.json\n"

        XCTAssertEqual(sut.buildDirectory(muterConfiguration), "/p/.build/out/Products/Debug")
    }

    func test_whenBinaryPathCommandSucceeds_thenFindTestArtifacts() {
        process.stdoutToBeReturned = "something"
        process.stdoutToBeReturned = "/path/to/binary/codecov/Package.json"

        _ = sut.run(with: muterConfiguration)

        XCTAssertEqual(
            process.executableURL?.path,
            "/usr/bin/find"
        )

        // On Linux, no `.xctest` was found, so the search goes on.
        #if !os(macOS)
        let name = "*-test-runner"
        #else
        let name = "*.xctest"
        #endif
        XCTAssertEqual(process.arguments, ["/path/to/binary", "-name", name])
    }

    #if !os(macOS)
    func test_whenFindTestArtifactsCommandSucceeds_thenGenerateCoverageTable() {
        process.stdoutToBeReturned = "something"
        process.stdoutToBeReturned = "/path/to/binary/codecov/Package.json"
        process.stdoutToBeReturned = "/path/to/testArtifact"
        process.stdoutToBeReturned = "/path/to/llvm-cov"

        _ = sut.run(with: muterConfiguration)

        XCTAssertEqual(
            process.executableURL?.path,
            "/path/to/llvm-cov"
        )

        XCTAssertEqual(
            process.arguments, [
                "report",
                "/path/to/testArtifact",
                "-instr-profile",
                "/path/to/binary/codecov/default.profdata",
                "--ignore-filename-regex=.build|Tests",
            ]
        )
    }
    #else
    func test_whenFindTestArtifactsCommandSucceeds_thenGenerateCoverageTable() {
        process.stdoutToBeReturned = "something"
        process.stdoutToBeReturned = "/path/to/binary/codecov/Package.json"
        process.stdoutToBeReturned = "/path/to/testArtifact"
        process.stdoutToBeReturned = "/path/to/xcrun"

        _ = sut.run(with: muterConfiguration)

        XCTAssertEqual(
            process.executableURL?.path,
            "/path/to/xcrun"
        )

        XCTAssertEqual(
            process.arguments, [
                "llvm-cov",
                "report",
                "/path/to/testArtifact/Contents/MacOS/testArtifact",
                "-instr-profile",
                "/path/to/binary/codecov/default.profdata",
                "--ignore-filename-regex=.build|Tests",
            ]
        )
    }
    #endif

    func test_whenGenerateCoverageTableCommandSucceeds_thenParseProjectCoverage() throws {
        process.stdoutToBeReturned = "something"
        process.stdoutToBeReturned = "/path/to/binary/codecov/Package.json"
        process.stdoutToBeReturned = "/path/to/testArtifact"
        process.stdoutToBeReturned = "/path/to/xcrun"
        process.stdoutToBeReturned = loadFixture("logFromllvm-cov.txt")

        let coverage = try XCTUnwrap(sut.run(with: muterConfiguration).get())

        XCTAssertEqual(
            coverage,
            .make(
                percent: 78,
                filesWithoutCoverage: [
                    "CLICommands/MuterError.swift",
                    "Extensions/Nullable.swift",
                    "Extensions/ProgressExtensions.swift",
                    "MutationTesting/MutationTestingAbortReason.swift",
                    "Muter.swift",
                ],
                indexStorePath: "/path/to/binary/index/store"
            )
        )
    }

    func test_ignoreFilesLessThanCoverageThreshold() throws {
        process.stdoutToBeReturned = "something"
        process.stdoutToBeReturned = "/path/to/binary/codecov/Package.json"
        process.stdoutToBeReturned = "/path/to/testArtifact"
        process.stdoutToBeReturned = "/path/to/xcrun"
        process.stdoutToBeReturned = loadFixture("logFromllvm-cov.txt")

        coverageThreshold = 50

        let coverage = try XCTUnwrap(sut.run(with: muterConfiguration).get())

        XCTAssertEqual(
            coverage,
            .make(
                percent: 78,
                filesWithoutCoverage: [
                    "CLICommands/MuterError.swift",
                    "CLICommands/RunCommand/Run.swift",
                    "Extensions/Nullable.swift",
                    "Extensions/ProgressExtensions.swift",
                    "MutationTesting/MutationTestingAbortReason.swift",
                    "MutationTesting/MutationTestingIODelegate.swift",
                    "Muter.swift",
                    "TestReporting/PlainText/PlainTextReporter.swift",
                    "TestReporting/Reporter.swift",
                ],
                indexStorePath: "/path/to/binary/index/store"
            )
        )
    }

    #if !os(macOS)
    func test_functionCoverage() throws {
        process.stdoutToBeReturned = "/build/directory/codecov/Package.json"
        process.stdoutToBeReturned = ""
        process.stdoutToBeReturned = "/build/CoreTests-test-runner\n/build/AppTests-test-runner\n"
        process.stdoutToBeReturned = "/path/to/coverage.profdata"
        process.stdoutToBeReturned = "/path/to/llvm-cov"
        process.stdoutToBeReturned = loadFixture("llvmCovExport.json")

        let functionsCoverage = sut.functionsCoverage(muterConfiguration)

        XCTAssertEqual(process.executableURL?.path, "/path/to/llvm-cov")
        XCTAssertEqual(
            process.arguments?.prefix(4),
            ["export", "/build/AppTests.so", "-object", "/build/CoreTests.so"]
        )
        XCTAssertFalse(functionsCoverage.regionsForFile("/path/to/file.swift").isEmpty)
    }
    #else
    func test_functionCoverage() throws {
        process.stdoutToBeReturned = "/build/directory/codecov/Package.json"
        process.stdoutToBeReturned = "/path/to/testExecutable.xctest"
        process.stdoutToBeReturned = "/path/to/testBinary"
        process.stdoutToBeReturned = "/path/to/coverage.profdata"
        process.stdoutToBeReturned = "/path/to/llvm-cov"
        process.stdoutToBeReturned = loadFixture("llvmCovExport.json")

        let functionsCoverage = sut.functionsCoverage(muterConfiguration)

        XCTAssertEqual(
            functionsCoverage.regionsForFile("/path/to/file.swift"), [
                .make(
                    lineStart: 14,
                    columnStart: 80,
                    lineEnd: 24,
                    columnEnd: 4,
                    executionCount: 0
                ),
            ]
        )
    }

    func test_functionCoverage_whenTheTestBundleHasDebugSymbols_thenUsesTheTestExecutable() throws {
        // Since Xcode 26, the .dSYM is inside the .xctest bundle, and its DWARF file has the same
        // name as the test executable, so `find` prints both.
        let executable = "/build/BonMotPackageTests.xctest/Contents/MacOS/BonMotPackageTests"
        process.stdoutToBeReturned = "/build/directory/codecov/Package.json"
        process.stdoutToBeReturned = "/build/BonMotPackageTests.xctest\n"
        process.stdoutToBeReturned = """
        /build/BonMotPackageTests.xctest/Contents/MacOS/BonMotPackageTests.dSYM/Contents/Resources/DWARF/BonMotPackageTests
        \(executable)

        """
        process.stdoutToBeReturned = "/path/to/coverage.profdata"
        process.stdoutToBeReturned = "/path/to/llvm-cov"
        process.stdoutToBeReturned = loadFixture("llvmCovExport.json")

        let functionsCoverage = sut.functionsCoverage(muterConfiguration)

        XCTAssertEqual(process.arguments?.prefix(3), ["llvm-cov", "export", executable])
        XCTAssertFalse(functionsCoverage.regionsForFile("/path/to/file.swift").isEmpty)
    }

    func test_functionCoverage_whenFindPrintsSeveralBundles_thenUsesTheFirst() throws {
        process.stdoutToBeReturned = "/build/directory/codecov/Package.json"
        process.stdoutToBeReturned = "/build/A.xctest\n/build/B.xctest\n"
        process.stdoutToBeReturned = "/build/A.xctest/Contents/MacOS/A\n"
        process.stdoutToBeReturned = "/path/to/coverage.profdata"
        process.stdoutToBeReturned = "/path/to/llvm-cov"
        process.stdoutToBeReturned = loadFixture("llvmCovExport.json")

        _ = sut.functionsCoverage(muterConfiguration)

        XCTAssertEqual(process.arguments?.prefix(3), ["llvm-cov", "export", "/build/A.xctest/Contents/MacOS/A"])
    }
    #endif
}
