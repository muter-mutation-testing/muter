import Foundation

final class MutationTestHandler {
    @Dependency(\.notificationCenter)
    private var notificationCenter
    @Dependency(\.fileManager)
    private var fileManager: FileSystemManager

    private lazy var observer: MutationTestObserver = .init(runOptions: options)

    let steps: [MutationStep]
    var state: AnyMutationTestState

    private let options: Run.Options

    init(
        options: Run.Options = .null,
        steps: [MutationStep] = .allSteps,
        state: MutationTestState = .init()
    ) {
        self.steps = steps
        self.state = state
        self.options = options
    }

    convenience init(
        options: Run.Options,
        steps: [MutationStep] = .allSteps
    ) {
        self.init(
            options: options,
            steps: steps.filtering(with: options),
            state: MutationTestState(from: options)
        )
    }

    func run() async throws {
        // Before the observer, which creates the logs folder next to the chosen folder.
        if let chosen = options.mutatedProjectDirectory {
            try CreateMutatedProjectDirectoryURL.validate(chosen, projectPath: fileManager.currentDirectoryPath)
        }

        startObserver()
        notifyMuterLaunched()
        try await runMutationsSteps()
    }

    private func startObserver() {
        observer.start()
    }

    private func notifyMuterLaunched() {
        notificationCenter.post(name: .muterLaunched, object: nil)
    }

    private func runMutationsSteps() async throws {
        for step in steps {
            let changes = try await step.run(with: state)
            state.apply(changes)
        }
    }
}

private extension [MutationStep] {
    static let allSteps: [MutationStep] = [
        UpdateCheck(),
        LoadConfiguration(),
        CreateMutatedProjectDirectoryURL(),
        PreviousRunCleanUp(),
        CopyProjectToTempDirectory(),
        DiscoverProjectCoverage(),
        DiscoverSourceFiles(),
        LoadSymbolIndex(),
        DiscoverMutationPoints(),
        CreateMuterTestPlan(),
        GenerateSwapFilePaths(),
        ApplySchemata(),
        BuildForTesting(),
        ProjectMappings(),
        PerformMutationTesting(),
    ]

    static let testPlanSteps: [MutationStep] = [
        UpdateCheck(),
        LoadConfiguration(),
        LoadMuterTestPlan(),
        BuildForTesting(),
        ProjectMappings(),
        PerformMutationTesting(),
    ]

    static let createTestPlanSteps: [MutationStep] = [
        UpdateCheck(),
        LoadConfiguration(),
        CreateMutatedProjectDirectoryURL(),
        PreviousRunCleanUp(),
        CopyProjectToTempDirectory(),
        DiscoverProjectCoverage(),
        DiscoverSourceFiles(),
        LoadSymbolIndex(),
        DiscoverMutationPoints(),
        ApplySchemata(),
        CreateMuterTestPlan(),
    ]

    func filtering(with options: Run.Options) -> [MutationStep] {
        var copy: [any MutationStep] = self

        if options.isUsingTestPlan {
            copy = [MutationStep].testPlanSteps
        } else {
            copy.removeAll { $0 is ProjectMappings }
        }

        if options.createTestPlan {
            copy = [MutationStep].createTestPlanSteps
        } else {
            copy.removeAll { $0 is CreateMuterTestPlan }
        }

        if options.skipCoverage {
            // The index store comes from the coverage build.
            copy.removeAll { $0 is DiscoverProjectCoverage || $0 is LoadSymbolIndex }
        }

        if options.skipUpdateCheck {
            copy.removeAll { $0 is UpdateCheck }
        }

        return copy
    }
}
