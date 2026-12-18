import Foundation

final class SwiftCoverage: BuildSystemCoverage {
    @Dependency(\.process)
    var process: ProcessFactory

    func run(
        with configuration: MuterConfiguration
    ) -> Result<Coverage, CoverageError> {
        guard runWithCoverageEnabled(using: configuration) != nil,
              let binaryPath = buildDirectory(configuration),
              let coverageReport = coverageReport(binaryPath)
        else {
            return .failure(.build)
        }

        let projectCoverage = projectCoverage(
            report: coverageReport,
            coverageThreshold: configuration.coverageThreshold
        )

        let functionsCoverage = functionsCoverage(configuration)

        return .success(
            Coverage(
                percent: projectCoverage.percent,
                filesWithoutCoverage: projectCoverage.filesWithoutCoverage,
                functionsCoverage: functionsCoverage,
                indexStorePath: Self.indexStorePath(binaryPath: binaryPath)
            )
        )
    }

    /// SwiftPM writes the index store into the folder of its build products, with both build
    /// engines: `.build/<triple>/debug/index/store` and `.build/out/Products/Debug/index/store`.
    static func indexStorePath(binaryPath: String) -> String {
        URL(fileURLWithPath: binaryPath).appendingPathComponent("index/store").path
    }

    /// Asks the test command itself, so that its arguments, such as `--package-path` or `--scratch-path`,
    /// choose the same build as the coverage run. It prints `<build folder>/codecov/<package>.json`.
    func buildDirectory(_ configuration: MuterConfiguration) -> String? {
        let output: String? = process().runProcess(
            url: configuration.testCommandExecutable,
            arguments: configuration.testCommandArguments + ["--show-codecov-path"]
        )

        return output?
            .split(separator: "\n")
            .last
            .map { String($0).trimmed }
            .flatMap(\.nilIfEmpty)
            .map { URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().path }
    }

    private func projectCoverage(
        report: String,
        coverageThreshold: Double = 0
    ) -> (percent: Int, filesWithoutCoverage: [FilePath]) {
        let files = report.stringsMatchingRegex("^(.)*.swift", options: .anchorsMatchLines)
        var percents = report.split(separator: "\n").compactMap { line in
            String(line)
                .stringsMatchingRegex("\\d{1,3}.\\d{1,2}%")
                .last?
                .replacingOccurrences(of: "%", with: "")
        }.compactMap { Double($0) }

        let percent = Int(percents.removeLast())
        let filesWithoutCoverage = zip(files, percents)
            .include { _, coverage in coverage <= coverageThreshold }
            .map(\.0)

        return (percent: percent, filesWithoutCoverage: filesWithoutCoverage)
    }

    private func coverageReport(_ binaryPath: String) -> String? {
        #if !os(macOS)
        let testBinaries = testBinariesWithoutBundle(at: binaryPath)
        guard !testBinaries.isEmpty else {
            return nil
        }

        let url = process().which("llvm-cov") ?? ""
        let arguments = ["report"] + llvmCovObjects(testBinaries) + [
            "-instr-profile",
            binaryPath + "/codecov/default.profdata",
            "--ignore-filename-regex=.build|Tests",
        ]
        #else
        guard let testArtifactPath = xctestExecutable(at: binaryPath) else {
            return nil
        }

        let packageTests = URL(fileURLWithPath: testArtifactPath)
            .deletingPathExtension()
            .lastPathComponent
        let url = process().which("xcrun") ?? ""
        let arguments = [
            "llvm-cov",
            "report",
            testArtifactPath + "/Contents/MacOS/\(packageTests)",
            "-instr-profile",
            binaryPath + "/codecov/default.profdata",
            "--ignore-filename-regex=.build|Tests",
        ]
        #endif
        return process().runProcess(
            url: url,
            arguments: arguments
        )
        .flatMap(\.nilIfEmpty)
        .map(\.trimmed)
    }
}
