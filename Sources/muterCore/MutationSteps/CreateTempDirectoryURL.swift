import Foundation

struct CreateMutatedProjectDirectoryURL: MutationStep {
    @Dependency(\.fileManager)
    private var fileManager: FileSystemManager

    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        guard let chosen = state.runOptions.mutatedProjectDirectory else {
            return [
                .tempDirectoryUrlCreated(URL(fileURLWithPath: destinationPath(with: state.projectDirectoryURL)))
            ]
        }

        let path = chosen.standardizedFileURL.path
        let projectPath = state.projectDirectoryURL.standardizedFileURL.path
        if path == projectPath || path.hasPrefix(projectPath + "/") {
            throw MuterError.literal(
                reason: "The mutated project directory \(path) is inside the project at \(projectPath). Choose a folder outside the project."
            )
        }

        let parent = (path as NSString).deletingLastPathComponent
        guard fileManager.fileExists(atPath: parent) else {
            throw MuterError.literal(
                reason: "The folder \(parent), which would hold the mutated project directory, does not exist."
            )
        }

        return [.tempDirectoryUrlCreated(URL(fileURLWithPath: path))]
    }

    private func destinationPath(
        with projectDirectoryURL: URL
    ) -> String {
        let lastComponent = projectDirectoryURL.lastPathComponent
        let modifiedDirectory = projectDirectoryURL.deletingLastPathComponent()
        let destination = modifiedDirectory.appendingPathComponent(lastComponent + "_mutated")
        return destination.path
    }
}
