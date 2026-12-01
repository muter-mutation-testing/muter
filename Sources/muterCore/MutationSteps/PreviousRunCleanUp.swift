#if os(Linux)
import Glibc
#else
import Darwin.C
#endif
import Foundation

struct PreviousRunCleanUp: MutationStep {
    @Dependency(\.fileManager)
    private var fileManager: FileSystemManager

    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        guard lockProject(state.projectDirectoryURL) else {
            throw MuterError.mutatedProjectInUse(path: state.mutatedProjectDirectoryURL.path)
        }

        guard fileManager.fileExists(
            atPath: state.mutatedProjectDirectoryURL.path
        )
        else {
            return []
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

    /// Takes an exclusive lock on the project folder, so a second run on the same project cannot delete
    /// the mutated copy this run uses. The descriptor stays open on purpose: the system releases the lock
    /// when Muter exits, even after a crash. `O_CLOEXEC` keeps the descriptor out of the processes Muter
    /// starts, which would otherwise hold the lock after Muter exits. Returns false only when another run
    /// holds the lock.
    private func lockProject(_ project: URL) -> Bool {
        let descriptor = open(project.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            return true
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let heldElsewhere = errno == EWOULDBLOCK
            close(descriptor)
            return !heldElsewhere
        }
        return true
    }
}
