import Foundation

struct PreviousRunCleanUp: MutationStep {
    @Dependency(\.fileManager)
    private var fileManager: FileSystemManager

    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        guard fileManager.fileExists(
            atPath: state.mutatedProjectDirectoryURL.path
        )
        else {
            return []
        }

        if state.runOptions.mutatedProjectDirectory != nil {
            throw MuterError.literal(
                reason: """
                The mutated project directory \(state.mutatedProjectDirectoryURL.path) already exists. \
                With --mutated-project-directory, Muter uses only a new folder, and never deletes one. \
                Delete it, or choose another path.
                """
            )
        }

        do {
            try fileManager.removeItem(
                atPath: state.mutatedProjectDirectoryURL.path
            )
            return []
        } catch {
            throw MuterError.removeProjectFromPreviousRunFailed(
                reason: error.localizedDescription
            )
        }
    }
}
