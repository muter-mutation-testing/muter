@testable import muterCore
import SwiftParser
import SwiftSyntax
import XCTest

/// With an index store, Remove Side Effects matches a call by the function that it calls, not by
/// its text. These tests skip when the toolchain has no `libIndexStore`.
final class RemoveSideEffectsIndexTests: XCTestCase {
    /// Each statement in `run` and `check` ends with a marker: `mutate` when the operator should
    /// remove it, `keep` when it should not.
    private static let fixture = """
    import Foundation

    func crash(_ message: String) -> Never {
        fatalError(message)
    }

    enum Locks {
        static func make() -> NSLock { NSLock() }
    }

    struct Document {
        func print() {}
        func exitFullScreen() {}
    }

    final class Printer {
        func send(_ job: String) {}
    }

    final class Worker {
        let semaphore = DispatchSemaphore(value: 0)
        let lock = Locks.make()
        let anyLock: NSLocking = NSRecursiveLock()
        let printer = Printer()

        func run(_ document: Document) {
            self.semaphore.wait() // keep: a semaphore
            lock.unlock() // keep: a lock that the file does not create
            printer.send("job") // mutate: the text has print, the call does not
            document.print() // mutate: a project method named print
            document.exitFullScreen() // mutate: the text has exit
            print("done") // keep: Swift.print
            track("run") // keep: in excludeCalls
            catalog() // mutate: the text has log, which excludeCalls names
            anyLock.lock() // keep: a lock behind a protocol
            consume(log()) // keep: log, in excludeCalls, is inside
            DispatchQueue.main.async { self.lock.unlock() } // keep: a lock call inside
        }

        func check(_ value: Int) {
            guard value > 0 else {
                crash("negative") // keep: it never returns
            }
            reload() // keep: a body with a guard is skipped, its guard body is mutated
        }

        func reload() {}
        func track(_ event: String) {}
        func catalog() {}
        func log() -> String { "" }
        func consume(_ value: String) {}
    }
    """

    private var directory: URL!
    private var sourceFile: URL!
    private var toolchain: SwiftToolchain!
    private var index: SymbolIndex!

    override func setUpWithError() throws {
        try super.setUpWithError()

        toolchain = try XCTUnwrap(SwiftToolchain.current(), "No Swift toolchain")
        guard let library = IndexStoreLibrary(toolchain: toolchain) else {
            throw XCTSkip("The toolchain at \(toolchain.usrDirectory.path) has no libIndexStore.")
        }

        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-side-effects-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sourceFile = directory.appendingPathComponent("Fixture.swift")
        try Self.fixture.write(to: sourceFile, atomically: true, encoding: .utf8)

        let store = directory.appendingPathComponent("Store")
        try IndexStoreFixture.compile([sourceFile], into: directory, indexStore: store, toolchain: toolchain)
        let occurrences = try IndexStore(path: store.path, library: library).occurrences(inFilesUnder: directory.path)
        index = SymbolIndex(
            occurrences: occurrences,
            signatures: SwiftDemangler(toolchain: toolchain).demangle(SymbolIndex.swiftFunctionUSRs(in: occurrences))
        )
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func test_removesOnlyTheCallsThatAreSafeToRemove() {
        XCTAssertEqual(mutatedLines(with: index), markedLines("// mutate"))
    }

    /// Without an index, the operator matches the text of a call, as before.
    func test_withoutAnIndex_matchesTheTextOfTheCall() {
        let mutated = mutatedLines(with: nil)

        XCTAssertFalse(mutated.contains { $0.hasPrefix("printer.send") }, "The text contains print")
        XCTAssertFalse(mutated.contains { $0.hasPrefix("catalog()") }, "The text contains log")
        XCTAssertTrue(mutated.contains { $0.hasPrefix("crash(") }, "The text tells nothing about Never")
    }

    /// All mutants build together, so the mutated file must build with all of them. A `guard` body
    /// without the call to `crash` falls through, which does not build.
    func test_theFileWithAllMutantsBuilds() throws {
        let code = Parser.parse(source: Self.fixture)
        let visitor = visitor(for: code, index: index)
        visitor.walk(code)
        let mapping = [visitor.schemataMappings].mergeByFilePath().numberedMutants().first
        let rewritten = MuterRewriter(try XCTUnwrap(mapping)).rewrite(code).description
        let mutatedFile = directory.appendingPathComponent("Mutated.swift")
        try rewritten.write(to: mutatedFile, atomically: true, encoding: .utf8)

        // "guard body must not fall through" comes from a pass after type checking.
        XCTAssertEqual(try compilerErrors(mutatedFile, arguments: ["-emit-sil", "-o", "/dev/null"]), "", rewritten)
    }

    // MARK: - Helpers

    private func visitor(for code: SourceFileSyntax, index: SymbolIndex?) -> RemoveSideEffectsOperator.Visitor {
        let visitor = RemoveSideEffectsOperator.Visitor(
            configuration: MuterConfiguration(excludeCallList: ["track", "log"]),
            sourceCodeInfo: SourceCodeInfo(path: sourceFile.path, code: code)
        )
        visitor.symbolIndex = index
        return visitor
    }

    private func mutatedLines(with index: SymbolIndex?) -> [String] {
        let code = Parser.parse(source: Self.fixture)
        let visitor = visitor(for: code, index: index)
        visitor.walk(code)
        let lines = Self.fixture.components(separatedBy: "\n")
        return Set(visitor.schemataMappings.mutationSchemata.map {
            lines[$0.position.line - 1].trimmingCharacters(in: .whitespaces)
        }).sorted()
    }

    private func markedLines(_ marker: String) -> [String] {
        Self.fixture.components(separatedBy: "\n")
            .filter { $0.contains(marker) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .sorted()
    }

    private func compilerErrors(_ file: URL, arguments: [String]) throws -> String {
        let process = Foundation.Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc"]
        #else
        process.executableURL = toolchain.tool("swiftc")
        process.arguments = []
        #endif
        process.arguments! += ["-parse-as-library", "-module-name", "Mutated"] + arguments + [file.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .filter { $0.contains("error:") }
            .joined(separator: "\n")
    }
}
