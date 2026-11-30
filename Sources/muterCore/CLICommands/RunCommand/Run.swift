import ArgumentParser
import Foundation

struct Run: RunCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Performs mutation testing for the Swift project contained within the current directory."
    )

    @Option(help: "Only mutate a given list of source code files.")
    var filesToMutate: [String] = []

    @Option(
        parsing: .upToNextOption,
        help: "The list of mutant operators to be used: \(MutationOperator.Id.description)",
        transform: {
            guard let `operator` = MutationOperator.Id(rawValue: $0) else {
                throw MuterError.literal(reason: MutationOperator.Id.description)
            }

            return `operator`
        }
    )
    var operators: [MutationOperator.Id] = MutationOperator.Id.allCases

    @Option(
        help: """
        Copy the project to this folder instead of <project>_mutated, so runs at the same time do not \
        share one. The folder must not exist, and must be outside the project. Muter also writes its \
        logs to <folder>_muter_logs, and clones parallel workers to <folder>_worker<n>, which it \
        deletes, so the project's path must not start with the folder's path. Muter leaves the folder \
        and its logs when the run ends: delete them yourself.
        """
    )
    var mutatedProjectDirectory: URL?

    @OptionGroup var options: RunArguments
    @OptionGroup var reportOptions: ReportArguments

    init() {}

    func run() async throws {
        let mutationOperatorsList = !operators.isEmpty
            ? operators
            : .allOperators

        let options = Run.Options(
            filesToMutate: filesToMutate,
            reportFormat: reportOptions.reportFormat,
            reportURL: reportOptions.reportURL,
            mutationOperatorsList: mutationOperatorsList,
            skipCoverage: options.skipCoverage,
            skipUpdateCheck: options.skipUpdateCheck,
            configurationURL: options.configurationURL,
            mutatedProjectDirectory: mutatedProjectDirectory
        )

        try await run(with: options)
    }
}
