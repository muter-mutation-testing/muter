import Foundation

let isMuterRunningKey = "IS_MUTER_RUNNING"
let isMuterRunningValue = "YES"
/// The environment variable that holds the number of the mutant to switch on.
let activeMutantKey = "MUTER_ACTIVE_MUTANT"

enum MuterProcessFactory {
    /// macOS system tool directories that SwiftPM, xcodebuild, and the
    /// Swift toolchain rely on for helpers like `unzip` (binary-target
    /// extraction), `git` (dependency resolution), `xcrun`, and
    /// `codesign`. They live on the parent shell's PATH for any normal
    /// developer setup, but spawning a Process from a sanitized launchd
    /// or LaunchAgent context can drop them. We re-prepend any that are
    /// missing so SwiftPM never loses access to system tools when muter
    /// runs the test command in the sandbox.
    private static let requiredSystemPathDirectories: [String] = [
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
    ]

    static func makeProcess() -> MuterProcess {
        let process = Foundation.Process()
        process.qualityOfService = .userInteractive

        // Preserve the parent environment (PATH, DEVELOPER_DIR, …). Do NOT set IS_MUTER_RUNNING here:
        // this factory also builds the `build-for-testing` process, and on some projects that extra
        // env var makes xcodebuild skip writing `build-request.json`, breaking BuildForTesting's parse.
        // Nothing reads IS_MUTER_RUNNING at build time; it's set on the test process (and xctestrun)
        // where schemata activation lives — see MutationTestingIODelegate.testProcess.
        process.environment = processEnvironment(inheriting: ProcessInfo.processInfo.environment)

        return process
    }

    /// The parent's environment, without IS_MUTER_RUNNING and with the system tool directories on PATH.
    /// The marker is set when Muter's own test suite is the one being mutation tested, and it must not
    /// reach the processes made here then either.
    static func processEnvironment(inheriting parent: [String: String]) -> [String: String] {
        var environment = parent
        environment[isMuterRunningKey] = nil
        environment["PATH"] = ensureRequiredSystemPaths(in: environment["PATH"])
        return environment
    }

    private static func ensureRequiredSystemPaths(in existing: String?) -> String {
        let separator = ":"
        let existingComponents = (existing ?? "")
            .split(separator: Character(separator))
            .map(String.init)
        let existingSet = Set(existingComponents)
        let missing = requiredSystemPathDirectories.filter { !existingSet.contains($0) }
        guard !missing.isEmpty else {
            return existing ?? requiredSystemPathDirectories.joined(separator: separator)
        }
        return (missing + existingComponents).joined(separator: separator)
    }
}
