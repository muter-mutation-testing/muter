import Foundation
@testable import muterCore

final class ProcessSpy: MuterProcess {
    var processIdentifier: Int32 { 0 }
    var terminationStatus: Int32 = 0
    var terminationHandler: (@Sendable (Foundation.Process) -> Void)? = nil
    var environment: [String: String]?
    var arguments: [String]?
    var executableURL: URL?
    var currentDirectoryURL: URL?
    var standardOutput: Any?
    var standardError: Any?

    private let queue = Queue<String>()
    var stdoutToBeReturned = "" {
        didSet {
            queue.enqueue(stdoutToBeReturned)
        }
    }

    var runCalled = false
    /// Set to simulate a process that can't be launched at all — what `Foundation.Process.run()` throws
    /// when `executableURL` names a file that doesn't exist.
    var runError: Error?
    /// Written to `standardOutput` when the process runs, like the output of a test command.
    var outputOnRun: String?
    func run() throws {
        runCalled = true

        if let runError {
            throw runError
        }

        if let outputOnRun, let handle = standardOutput as? FileHandle {
            try handle.write(contentsOf: Data(outputOnRun.utf8))
        }
    }

    var waitUntilExitCalled = false
    func waitUntilExit() {
        waitUntilExitCalled = true
    }

    func runProcess(url: String, arguments args: [String]) -> Data? {
        executableURL = URL(string: url)
        arguments = args

        print("WARNING: Missing return for \(url) \(args.joined(separator: " "))")
        
        return queue.dequeue()?.data(using: .utf8)
    }

    var terminateCalled = false
    func terminate() {
        terminateCalled = true
    }

    func interrupt() {}

    // Override the protocol's default `terminateTree()` so tests can assert the timeout handler
    // reaches for the tree-kill without invoking the real `ps`/`kill` path.
    private(set) var terminateTreeCalled = false
    func terminateTree() {
        terminateTreeCalled = true
    }
}
