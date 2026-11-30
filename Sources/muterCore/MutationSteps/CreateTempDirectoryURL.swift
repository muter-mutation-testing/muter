import Foundation

struct CreateMutatedProjectDirectoryURL: MutationStep {
    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        // MutationTestHandler has already checked a chosen folder, before anything used it.
        guard let chosen = state.runOptions.mutatedProjectDirectory else {
            return [
                .tempDirectoryUrlCreated(URL(fileURLWithPath: destinationPath(with: state.projectDirectoryURL)))
            ]
        }

        return try [.tempDirectoryUrlCreated(URL(fileURLWithPath: Self.resolvedPath(of: chosen)))]
    }

    /// Refuses a chosen folder that would put Muter's folders inside the project, or on top of it.
    ///
    /// Muter creates the folder, `<folder>_muter_logs`, and `<folder>_worker<n>` for parallel workers,
    /// and deletes the worker folders. So the project must not be one of them: its resolved path must
    /// not start with the folder's resolved path. Paths are resolved with realpath and compared without
    /// case, as on the default macOS volume.
    static func validate(_ chosen: URL, projectPath: String) throws {
        let path = chosen.path
        let folder = try resolvedPath(of: chosen)
        let project = realPath(projectPath) ?? projectPath
        let lowercasedFolder = folder.lowercased()
        let lowercasedProject = project.lowercased()

        if lowercasedFolder == lowercasedProject || lowercasedFolder.hasPrefix(lowercasedProject + "/") {
            throw MuterError.literal(
                reason: "The mutated project directory \(path) is inside the project at \(project). Choose a folder outside the project."
            )
        }

        if lowercasedProject.hasPrefix(lowercasedFolder) {
            throw MuterError.literal(
                reason: """
                The project at \(project) starts with the path of the mutated project directory \(path). \
                Muter also creates \(folder)_worker<n> and \(folder)_muter_logs, and deletes the worker folders, \
                so it could write into or delete the project. Choose another path.
                """
            )
        }
    }

    /// The chosen folder as the file system finds it: links resolved before `..`, as realpath does.
    /// The check, the copy and the logs all use this one path.
    static func resolvedPath(of chosen: URL) throws -> String {
        let path = chosen.path
        if let resolved = realPath(path) {
            return resolved
        }

        let parent = (path as NSString).deletingLastPathComponent
        guard let resolvedParent = realPath(parent) else {
            throw MuterError.literal(
                reason: "The folder \(parent), which would hold the mutated project directory, does not exist."
            )
        }

        return (resolvedParent as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else {
            return nil
        }
        defer { free(resolved) }
        return String(cString: resolved)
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
