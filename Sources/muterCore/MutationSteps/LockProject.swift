#if os(Linux)
import Glibc
#else
import Darwin.C
#endif
import Foundation

/// Takes an exclusive lock on the project folder, so a second run on the same project stops before it
/// deletes or changes the mutated copy that this run uses.
///
/// The descriptor stays open on purpose: the system releases the lock when Muter exits, even after a
/// crash. `O_CLOEXEC` keeps the descriptor out of the processes Muter starts, which would otherwise hold
/// the lock after Muter exits. If the folder cannot be opened, or the file system does not support
/// `flock`, the run goes ahead without the lock.
final class LockProject: MutationStep {
    private(set) var descriptor: Int32?

    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        guard descriptor == nil else {
            return []
        }

        let project = state.projectDirectoryURL.path
        let opened = open(project, O_RDONLY | O_CLOEXEC)
        guard opened >= 0 else {
            return []
        }

        guard flock(opened, LOCK_EX | LOCK_NB) == 0 else {
            let heldElsewhere = errno == EWOULDBLOCK
            close(opened)
            if heldElsewhere {
                throw MuterError.projectInUse(path: project)
            }
            return []
        }

        descriptor = opened
        return []
    }

    /// Releases the lock before Muter exits. Only tests need it.
    func release() {
        guard let descriptor else {
            return
        }

        close(descriptor)
        self.descriptor = nil
    }
}
