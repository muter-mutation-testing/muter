import Foundation
import Yams

struct MuterConfiguration: Equatable, Codable {
    let testCommandArguments: [String]
    let testCommandExecutable: String
    /// File exclusion list.
    let excludeFileList: [String]
    /// Exclusion list of functions for Remove Side Effects.
    let excludeCallList: [String]
    let coverageThreshold: Double
    let testSuiteTimeout: Double?
    /// How many mutants to test at once (`mutationTestWorkers:`). Each worker runs the test command in
    /// its own clone of the mutated project, because `swift test` locks the package's build directory.
    /// Only SwiftPM projects run in parallel; nil or 1 tests one mutant at a time.
    let mutationTestWorkers: Int?
    /// Optional explicit build system from the `buildSystem:` config key. When set it overrides the
    /// executable-basename heuristic — needed when `executable` is a wrapper script (e.g. one that
    /// restores env / forwards SIMCTL_CHILD_ vars) whose filename isn't literally `xcodebuild`/`swift`.
    let explicitBuildSystem: BuildSystem?

    var buildSystem: BuildSystem {
        if let explicitBuildSystem, explicitBuildSystem != .unknown {
            return explicitBuildSystem
        }

        guard let buildSystem = testCommandExecutable.components(separatedBy: "/").last?.trimmed else {
            return .unknown
        }

        return BuildSystem(rawValue: buildSystem)
    }

    enum CodingKeys: String, CodingKey {
        case testCommandArguments = "arguments"
        case testCommandExecutable = "executable"
        case excludeFileList = "exclude"
        case excludeCallList = "excludeCalls"
        case coverageThreshold
        case testSuiteTimeout = "mutationTestTimeout"
        case mutationTestWorkers
        case explicitBuildSystem = "buildSystem"
    }

    init(
        executable: String = "",
        arguments: [String] = [],
        excludeList: [String] = [],
        excludeCallList callList: [String] = [],
        coverageThreshold threshold: Double = 0,
        testSuiteTimeOut timeout: Double? = nil,
        mutationTestWorkers workers: Int? = nil,
        buildSystem: BuildSystem? = nil
    ) {
        testCommandExecutable = executable
        testCommandArguments = arguments
        excludeFileList = excludeList
        excludeCallList = callList
        coverageThreshold = threshold
        testSuiteTimeout = timeout
        mutationTestWorkers = workers
        explicitBuildSystem = buildSystem
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        testCommandExecutable = try container.decode(String.self, forKey: .testCommandExecutable)
        testCommandArguments = try container.decode([String].self, forKey: .testCommandArguments)

        excludeFileList = container.decode([String].self, default: [], forKey: .excludeFileList)
        excludeCallList = container.decode([String].self, default: [], forKey: .excludeCallList)
        coverageThreshold = container.decode(Double.self, default: 0, forKey: .coverageThreshold)
        testSuiteTimeout = try container.decodeIfPresent(Double.self, forKey: .testSuiteTimeout)
            ?? (try container.decodeIfPresent(Int.self, forKey: .testSuiteTimeout)).flatMap(Double.init)
        mutationTestWorkers = try container.decodeIfPresent(Int.self, forKey: .mutationTestWorkers)
        explicitBuildSystem = (try container.decodeIfPresent(String.self, forKey: .explicitBuildSystem))
            .map(BuildSystem.init(rawValue:))
    }

    /// The number of mutants to test at once: `mutationTestWorkers` for a SwiftPM project, at least 1;
    /// always 1 for other build systems, whose test runs share an `.xctestrun` file and DerivedData.
    var workerCount: Int {
        guard buildSystem == .swift else { return 1 }
        return max(1, mutationTestWorkers ?? 1)
    }

    /// This configuration with `testSuiteTimeout` set to `timeout`, unless it already has one.
    func withDefaultTestSuiteTimeout(_ timeout: TimeInterval) -> MuterConfiguration {
        guard testSuiteTimeout == nil else { return self }
        return MuterConfiguration(
            executable: testCommandExecutable,
            arguments: testCommandArguments,
            excludeList: excludeFileList,
            excludeCallList: excludeCallList,
            coverageThreshold: coverageThreshold,
            testSuiteTimeOut: timeout,
            mutationTestWorkers: mutationTestWorkers,
            buildSystem: explicitBuildSystem
        )
    }

    init(from data: Data) throws {
        do {
            self = try YAMLDecoder().decode(MuterConfiguration.self, from: data)
        } catch {
            self = try JSONDecoder().decode(MuterConfiguration.self, from: data)
        }
    }
}

extension MuterConfiguration {
    /// A copy of this configuration whose test command runs `executable`.
    func withExecutable(_ executable: String) -> MuterConfiguration {
        MuterConfiguration(
            executable: executable,
            arguments: testCommandArguments,
            excludeList: excludeFileList,
            excludeCallList: excludeCallList,
            coverageThreshold: coverageThreshold,
            testSuiteTimeOut: testSuiteTimeout,
            mutationTestWorkers: mutationTestWorkers,
            buildSystem: explicitBuildSystem
        )
    }
}

extension MuterConfiguration {
    static let fileName = "muter.conf"
    static let `extension` = "yml"
    static let fileNameWithExtension = "\(fileName).\(`extension`)"
    static let legacyFileNameWithExtension = "\(fileName).json"
}

extension MuterConfiguration {
    var asData: Data {
        let encoder = YAMLEncoder()
        return (try! encoder.encode(self)).data(using: .utf8)!
    }
}

extension MuterConfiguration {
    var enableCoverageArguments: [String] {
        let arguments = testCommandArguments

        switch buildSystem {
        case .xcodebuild:
            // Xcode prints no build settings, such as BUILD_DIR, for a Swift package, so for a package
            // Muter chooses the build folder itself. Projects and workspaces keep their own build
            // location (for example SYMROOT in an .xcconfig), which -derivedDataPath would not override.
            let arguments = testsSwiftPackageWithXcodebuild ? argumentsWithDerivedDataPath : arguments
            return arguments + ["-enableCodeCoverage", "YES"] + indexStoreArguments
        case .swift:
            return arguments + ["--enable-code-coverage"] + indexStoreArguments

        case .unknown:
            return arguments
        }
    }

    /// Asks the coverage build to also write an index store, which tells Muter the types in the
    /// code. `xcodebuild` writes none by default. A setting that the user gives in the test
    /// command wins.
    private var indexStoreArguments: [String] {
        switch buildSystem {
        case .xcodebuild:
            let isSet = testCommandArguments.contains { $0.hasPrefix("COMPILER_INDEX_STORE_ENABLE=") }
            return isSet ? [] : ["COMPILER_INDEX_STORE_ENABLE=YES"]
        case .swift:
            let isSet = testCommandArguments.contains { $0 == "--enable-index-store" || $0 == "--disable-index-store" }
            return isSet ? [] : ["--enable-index-store"]
        case .unknown:
            return []
        }
    }

    var buildForTestingArguments: [String] {
        let arguments = testCommandArguments

        switch buildSystem {
        case .xcodebuild:
            return testArgumentsWithtDerivedData() + ["clean", "build-for-testing"]
        case .swift,
             .unknown:
            return arguments
        }
    }

    var derivedDataPath: String {
        guard let index = derivedDataArgumentIndex() else {
            return defaultDerivedData
        }

        return testCommandArguments[index + 1]
    }
    
    private var defaultDerivedData: String { "DerivedData" }

    func testWithoutBuildArguments(with testRunFile: String) -> [String] {
        let arguments = testCommandArguments
        switch buildSystem {
        case .xcodebuild:
            guard let destinationIndex = indexOfArgument("-destination") else {
                return arguments
            }
            return [
                "test-without-building",
                testCommandArguments[destinationIndex],
                testCommandArguments[destinationIndex + 1],
                "-xctestrun",
                testRunFile,
                // When a test fails, xcodebuild collects diagnostics of the simulator, which can take
                // minutes. Each killed mutant has a failing test, and Muter does not read them.
                "-collect-test-diagnostics",
                "never",
            ] + testSelectionArguments
        case .swift:
            return arguments + ["--skip-build"]
        case .unknown:
            return arguments
        }
    }

    /// xcodebuild flags that choose which tests run, or how they run in parallel. `build-for-testing`
    /// does not write them to the `.xctestrun` file, so each mutant's `test-without-building` needs
    /// them too. Retry and repeat flags are left out: a retry can pass a test that a mutant broke.
    private static let testSelectionFlags: Set<String> = [
        "-only-testing",
        "-skip-testing",
        "-only-test-configuration",
        "-skip-test-configuration",
        "-parallel-testing-enabled",
        "-parallel-testing-worker-count",
        "-maximum-parallel-testing-workers",
    ]

    /// The test-selection flags in the test command, with their values, in their order. A flag is
    /// joined to its value (`-only-testing:Target/Class`) or followed by it (`-only-testing Target/Class`).
    var testSelectionArguments: [String] {
        var result: [String] = []
        var index = testCommandArguments.startIndex
        while index < testCommandArguments.endIndex {
            let argument = testCommandArguments[index]
            let next = testCommandArguments.index(after: index)
            if Self.testSelectionFlags.contains(argument), next < testCommandArguments.endIndex {
                result += [argument, testCommandArguments[next]]
                index = testCommandArguments.index(after: next)
                continue
            }
            if let flag = argument.split(separator: ":", maxSplits: 1).first,
               argument.contains(":"),
               Self.testSelectionFlags.contains(String(flag)) {
                result.append(argument)
            }
            index = next
        }
        return result
    }

    private func indexOfArgument(_ arg: String) -> Int? {
        testCommandArguments.firstIndex(of: arg)
    }

    private func derivedDataArgumentIndex() -> Int? {
        indexOfArgument("-derivedDataPath")
    }

    /// An xcodebuild command without `-project` or `-workspace` runs on the Swift package in the
    /// current folder.
    var testsSwiftPackageWithXcodebuild: Bool {
        buildSystem == .xcodebuild
            && indexOfArgument("-project") == nil
            && indexOfArgument("-workspace") == nil
    }

    /// The test command with `-derivedDataPath`, added only when the user did not set one.
    var argumentsWithDerivedDataPath: [String] {
        derivedDataArgumentIndex() == nil
            ? testCommandArguments + ["-derivedDataPath", defaultDerivedData]
            : testCommandArguments
    }

    /// Options whose value is a name the user picks, so it could be `test`.
    private static let optionsWithANamedValue: Set<String> = [
        "-scheme", "-target", "-configuration", "-testPlan",
        "-derivedDataPath", "-resultBundlePath", "-archivePath", "-xcconfig",
    ]

    /// The `test` action, not an option's value such as `-scheme test`.
    private func testActionIndex() -> Int? {
        let arguments = testCommandArguments
        return arguments.indices.first {
            arguments[$0] == "test"
                && ($0 == 0 || !Self.optionsWithANamedValue.contains(arguments[$0 - 1]))
        }
    }

    private func testArgumentsWithtDerivedData() -> [String] {
        guard let testArgsIndex = testActionIndex() else {
            return testCommandArguments
        }

        var args = testCommandArguments
        args.remove(at: testArgsIndex)

        if derivedDataArgumentIndex() == nil {
            args.append("-derivedDataPath")
            args.append(defaultDerivedData)
        }

        return args
    }
}
