@testable import muterCore
import XCTest

final class LoadSymbolIndexTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("muter-load-index-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    private func state(indexStorePath: String?, sourceFiles: [String] = []) -> MutationTestState {
        let state = MutationTestState()
        state.apply([
            .projectCoverage(Coverage(percent: 100, indexStorePath: indexStorePath)),
            .sourceFileCandidatesDiscovered(sourceFiles),
        ])
        return state
    }

    func test_withoutAnIndexStore_nothingChanges() async throws {
        let changes = try await LoadSymbolIndex().run(with: state(indexStorePath: nil))

        XCTAssertEqual(changes, [])
    }

    func test_whenTheIndexStoreIsMissing_nothingChanges() async throws {
        let missing = directory.appendingPathComponent("NoStore").path

        let changes = try await LoadSymbolIndex().run(with: state(indexStorePath: missing))

        XCTAssertEqual(changes, [])
    }

    func test_withoutLibIndexStore_nothingChanges() async throws {
        let changes = try await LoadSymbolIndex(loadLibrary: { nil })
            .run(with: state(indexStorePath: directory.path))

        XCTAssertEqual(changes, [])
    }

    /// Only the files that Muter can mutate are read, and a path through a symbolic link matches
    /// the path that the compiler recorded.
    func test_readsTheIndexOfTheSourceFileCandidates() async throws {
        let toolchain = try XCTUnwrap(SwiftToolchain.current(), "No Swift toolchain")
        guard IndexStoreLibrary(toolchain: toolchain) != nil else {
            throw XCTSkip("The toolchain at \(toolchain.usrDirectory.path) has no libIndexStore.")
        }

        let sources = directory.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let mutated = sources.appendingPathComponent("Mutated.swift")
        let other = sources.appendingPathComponent("Other.swift")
        try "func alpha() -> Int { 1 + 2 }\n".write(to: mutated, atomically: true, encoding: .utf8)
        try "func omega() -> Int { 3 + 4 }\n".write(to: other, atomically: true, encoding: .utf8)
        let store = directory.appendingPathComponent("Store")
        try IndexStoreFixture.compile([mutated, other], into: directory, indexStore: store, toolchain: toolchain)

        let link = directory.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sources)
        let candidate = link.appendingPathComponent("Mutated.swift").path

        let changes = try await LoadSymbolIndex()
            .run(with: state(indexStorePath: store.path, sourceFiles: [candidate]))

        guard case let .symbolIndexLoaded(index) = try XCTUnwrap(changes.first) else {
            return XCTFail("Expected a symbol index, got \(changes)")
        }
        XCTAssertEqual(index.definedSymbol(inFile: candidate, line: 1, column: 6)?.name, "alpha()")
        XCTAssertEqual(index.referencedSymbol(inFile: candidate, line: 1, column: 25)?.name, "+(_:_:)")
        XCTAssertNil(index.definedSymbol(inFile: other.path, line: 1, column: 6))
    }

    /// Only functions need a signature, so only they go to `swift-demangle`, also the ones from
    /// other modules.
    func test_demanglesTheFunctions() async throws {
        let toolchain = try XCTUnwrap(SwiftToolchain.current(), "No Swift toolchain")
        guard IndexStoreLibrary(toolchain: toolchain) != nil else {
            throw XCTSkip("The toolchain at \(toolchain.usrDirectory.path) has no libIndexStore.")
        }

        let file = directory.appendingPathComponent("Sample.swift")
        try "func sample(_ a: Int, _ b: Int) -> Bool { a + b > max(a, b) }\n"
            .write(to: file, atomically: true, encoding: .utf8)
        let store = directory.appendingPathComponent("Store")
        try IndexStoreFixture.compile([file], into: directory, indexStore: store, toolchain: toolchain)

        var demangled: [String] = []
        let changes = try await LoadSymbolIndex(demangle: { usrs in
            demangled = usrs
            return LoadSymbolIndex.toolchainDemangle(usrs)
        }).run(with: state(indexStorePath: store.path, sourceFiles: [file.path]))

        guard case let .symbolIndexLoaded(index) = try XCTUnwrap(changes.first) else {
            return XCTFail("Expected a symbol index, got \(changes)")
        }
        XCTAssertEqual(demangled.count, 4, "sample, +, > and max, not the parameters: \(demangled)")
        let plus = try XCTUnwrap(index.referencedSymbol(inFile: file.path, line: 1, column: 45))
        XCTAssertEqual(index.signature(of: plus), "static Swift.Int.+ infix(Swift.Int, Swift.Int) -> Swift.Int")
        let sample = try XCTUnwrap(index.definedSymbol(inFile: file.path, line: 1, column: 6))
        XCTAssertEqual(index.signature(of: sample), "Fixture.sample(Swift.Int, Swift.Int) -> Swift.Bool")
        let max = try XCTUnwrap(index.referencedSymbol(inFile: file.path, line: 1, column: 51))
        XCTAssertEqual(index.signature(of: max)?.hasPrefix("Swift.max"), true, "\(index.signature(of: max) ?? "")")
    }
}
