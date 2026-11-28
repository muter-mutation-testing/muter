@testable import muterCore
import SwiftParser
import SwiftSyntax
import XCTest

/// Relational Operator Replacement and Conditional Boundary Replacement with an index store. The
/// tests compile a fixture with an index store, and skip when the toolchain has no `libIndexStore`.
final class ComparisonOperatorTests: XCTestCase {
    /// Each line with a comparison ends with the operators that should change it: `ror`, `cbr`, or
    /// `none`.
    private static let fixture = """
    import Foundation

    struct Point: Comparable {
        let x: Int

        static func < (lhs: Point, rhs: Point) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }
    }

    /// `<` without `Comparable`: no `<=`, `>` or `>=`.
    struct Loose {
        let x: Int

        static func < (lhs: Loose, rhs: Loose) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }
    }

    /// `==` without `Equatable`: no `!=`.
    struct Same {
        let x: Int

        static func == (lhs: Same, rhs: Same) -> Bool {
            lhs.x == rhs.x // ror: Int
        }
    }

    /// A free `<` without `Comparable`.
    func < (lhs: Same, rhs: Same) -> Bool {
        lhs.x < rhs.x // ror cbr: Int
    }

    /// All four operators without `Comparable`.
    struct Ranged {
        let x: Int

        static func < (lhs: Ranged, rhs: Ranged) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }

        static func <= (lhs: Ranged, rhs: Ranged) -> Bool {
            lhs.x <= rhs.x // ror cbr: Int
        }

        static func > (lhs: Ranged, rhs: Ranged) -> Bool {
            lhs.x > rhs.x // ror cbr: Int
        }

        static func >= (lhs: Ranged, rhs: Ranged) -> Bool {
            lhs.x >= rhs.x // ror cbr: Int
        }
    }

    /// `Comparable`, and a `<` with an `Int`, which has no `<=` or `>=`.
    struct Score: Comparable {
        let x: Int

        static func < (lhs: Score, rhs: Score) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }

        static func < (lhs: Score, rhs: Int) -> Bool {
            lhs.x < rhs // ror cbr: Int
        }
    }

    /// `<` as a member, and `<=` as a free function.
    struct Mixed {
        let x: Int

        static func < (lhs: Mixed, rhs: Mixed) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }
    }

    func <= (lhs: Mixed, rhs: Mixed) -> Bool {
        lhs.x <= rhs.x // ror cbr: Int
    }

    /// `<`, and a `<=` that only this file can use.
    struct Hidden {
        let x: Int

        static func < (lhs: Hidden, rhs: Hidden) -> Bool {
            lhs.x < rhs.x // ror cbr: Int
        }

        fileprivate static func <= (lhs: Hidden, rhs: Hidden) -> Bool {
            lhs.x <= rhs.x // ror cbr: Int
        }
    }

    enum Level: Comparable {
        case low, high
    }

    struct Box: Equatable {
        let x: Int
    }

    func comparisons(
        _ a: Int, _ b: Double, _ c: String, _ d: Date,
        _ p: Point, _ q: Point, _ l: Loose, _ m: Loose, _ s: Same, _ t: Same,
        _ r: Ranged, _ v: Level, _ w: Level, _ x: Box, _ y: Box, _ e: Score, _ g: Mixed, _ h: Hidden
    ) -> [Bool] {
        var results: [Bool] = []
        results.append(a < 3) // ror cbr: Int
        results.append(b <= 1) // ror cbr: Double
        results.append(c >= "a") // ror cbr: String
        results.append(d > d) // ror cbr: Date
        results.append((a, a) < (a, a)) // ror cbr: tuples
        results.append(p < q) // ror cbr: a project type that is Comparable
        results.append(p >= q) // ror cbr: from Comparable
        results.append(l < m) // none: Loose has no >= and no <=
        results.append(s == t) // none: Same has no !=
        results.append(s < t) // none: Same has no >= and no <=
        results.append(r < r) // ror cbr: Ranged defines >= and <=
        results.append(v < w) // ror cbr: an enum that is Comparable
        results.append(x != y) // ror: Equatable
        results.append(e < e) // ror cbr: Score is Comparable
        results.append(e < a) // none: Score has no >= or <= with an Int
        results.append(g < g) // cbr: Mixed has a free <=, but no >=
        results.append(h < h) // cbr: the fileprivate <= of Hidden is in this file
        return results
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
            .appendingPathComponent("muter-comparisons-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sourceFile = directory.appendingPathComponent("Fixture.swift")
        try Self.fixture.write(to: sourceFile, atomically: true, encoding: .utf8)

        let store = directory.appendingPathComponent("Store")
        try IndexStoreFixture.compile([sourceFile], into: directory, indexStore: store, toolchain: toolchain)
        index = LoadSymbolIndex.index(
            of: try IndexStore(path: store.path, library: library),
            files: [sourceFile.path],
            projectDirectory: directory.path,
            demangle: SwiftDemangler(toolchain: toolchain).demangle
        )
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    func test_relationalOperatorReplacement_changesOnlyToOperatorsThatTheTypeHas() {
        XCTAssertEqual(mutatedLines(.ror, index: index), markedLines("ror"))
    }

    func test_conditionalBoundaryReplacement_changesOnlyToOperatorsThatTheTypeHas() {
        XCTAssertEqual(mutatedLines(.cbr, index: index), markedLines("cbr"))
    }

    func test_conditionalBoundaryReplacement_movesTheBoundary() {
        let changes = Set(mutants(.cbr, index: index).map { "\($0.snapshot.before) \($0.snapshot.after)" })

        XCTAssertEqual(changes, ["< <=", "<= <", "> >=", ">= >"])
    }

    /// Without an index, Relational Operator Replacement changes every comparison, as before, and
    /// Conditional Boundary Replacement changes none.
    func test_withoutAnIndex() {
        let comparisons = Self.fixture.components(separatedBy: "\n").filter { $0.contains("// ror") || $0.contains("// cbr") || $0.contains("// none") }

        XCTAssertEqual(mutatedLines(.ror, index: nil).count, comparisons.count)
        XCTAssertEqual(mutants(.cbr, index: nil), [])
    }

    /// All mutants build together, so the mutated file must build with all of them.
    func test_theFileWithAllMutantsBuilds() throws {
        for id in [MutationOperator.Id.ror, .cbr] {
            let code = Parser.parse(source: Self.fixture)
            let visitor = visitor(id, for: code, index: index)
            visitor.walk(code)
            let mapping = [visitor.schemataMappings].mergeByFilePath().numberedMutants().first
            let rewritten = MuterRewriter(try XCTUnwrap(mapping)).rewrite(code).description
            let mutatedFile = directory.appendingPathComponent("Mutated\(id.rawValue).swift")
            try rewritten.write(to: mutatedFile, atomically: true, encoding: .utf8)

            XCTAssertEqual(try compilerErrors(mutatedFile), "", "\(id.rawValue)\n\(rewritten)")
        }
    }

    /// A package can extend a type of the system with an operator. Its module is the package, so
    /// the operator does not count as one of the system.
    func test_moduleOfASignature() {
        XCTAssertEqual(SymbolIndex.module(of: "static Swift.Int.< infix(Swift.Int, Swift.Int) -> Swift.Bool"), "Swift")
        XCTAssertEqual(SymbolIndex.module(of: "Swift.< infix<A, B>((A, B), (A, B)) -> Swift.Bool"), "Swift")
        XCTAssertEqual(
            SymbolIndex.module(of: "static (extension in Swift):Swift.Comparable<A>.>= infix(A, A) -> Swift.Bool"),
            "Swift"
        )
        XCTAssertEqual(
            SymbolIndex.module(of: "static (extension in Pkg):Swift.Int.< infix(Swift.Int, Swift.String) -> Swift.Bool"),
            "Pkg"
        )
    }

    /// The index has no access levels, so Muter reads them from the declaration.
    func test_reachOfADeclaration() throws {
        let source = """
        public struct Open {
            public static func a() {}
            static func b() {}
            private static func c() {}
            fileprivate static func d() {}
        }
        public extension Open {
            static func e() {}
        }
        extension Open {
            static func f() {}
        }
        private func g() {}
        """
        let file = directory.appendingPathComponent("Access.swift")
        try source.write(to: file, atomically: true, encoding: .utf8)
        let lines = source.components(separatedBy: "\n")
        func reach(of name: String) -> ComparisonOperator.Reach? {
            let line = lines.firstIndex { $0.contains("func \(name)()") }!
            let column = lines[line].utf8.distance(
                from: lines[line].startIndex,
                to: lines[line].range(of: "func \(name)")!.upperBound
            )
            return ComparisonOperator.reach(of: IndexOccurrence(
                filePath: file.path, line: line + 1, column: column,
                roles: .definition, symbol: IndexSymbol(name: name, usr: name, kind: .staticMethod), relations: []
            ))
        }

        XCTAssertEqual(reach(of: "a"), .everywhere)
        XCTAssertEqual(reach(of: "b"), .module)
        XCTAssertEqual(reach(of: "c"), .nowhere)
        XCTAssertEqual(reach(of: "d"), .file)
        XCTAssertEqual(reach(of: "e"), .everywhere, "A public extension makes its members public")
        XCTAssertEqual(reach(of: "f"), .module)
        XCTAssertEqual(reach(of: "g"), .file, "private at file scope is fileprivate")
    }

    /// Relational Operator Replacement keeps every mutant that the index does not prove wrong. The
    /// types conform through a protocol, a superclass, an extension in a file that Muter does not
    /// mutate, or conditionally, and some have `private` names or generic operators.
    func test_relationalOperatorReplacement_skipsOnlyOnProof() throws {
        let source = """
        import Foundation
        protocol Mine: Comparable {}
        struct Inherited: Mine {
            static func < (l: Inherited, r: Inherited) -> Bool { true }
        }
        struct Far {
            static func < (l: Far, r: Far) -> Bool { true }
            static func == (l: Far, r: Far) -> Bool { true }
        }
        struct Generic<T> {
            static func < (l: Generic, r: Generic) -> Bool { true }
        }
        extension Generic: Equatable, Comparable where T: Equatable {
            static func == (l: Generic, r: Generic) -> Bool { true }
        }
        class Base: Equatable {
            static func == (l: Base, r: Base) -> Bool { true }
        }
        final class Sub: Base {
            static func == (l: Sub, r: Sub) -> Bool { true }
        }
        private struct Hidden: Comparable {
            static func < (l: Hidden, r: Hidden) -> Bool { true }
        }
        enum Color {
            case red
            static func == (l: Color, r: Color) -> Bool { true }
        }
        protocol Ranked {}
        extension Ranked {
            static func < (l: Self, r: Self) -> Bool { true }
            static func >= (l: Self, r: Self) -> Bool { true }
        }
        struct Card: Ranked {
            static func < (l: Card, r: Card) -> Bool { true }
        }
        struct Elsewhere {
            static func < (l: Elsewhere, r: Elsewhere) -> Bool { true }
        }
        struct Loose: Codable {
            static func < (l: Loose, r: Loose) -> Bool { true }
        }
        struct Inner {
            static func < (l: Inner, r: Inner) -> Bool { true }
            private static func >= (l: Inner, r: Inner) -> Bool { true }
            func compare(_ o: Inner) -> Bool {
                o < o // none: Swift does not find a private member operator
            }
        }
        struct Outer {
            private struct Nested {
                static func < (l: Nested, r: Nested) -> Bool { true }
                static func >= (l: Nested, r: Nested) -> Bool { true }
            }
            private func compare(_ o: Nested) -> Bool {
                o < o // ror: a private nested type
            }
        }
        private func comparisons(_ i: Inherited, _ f: Far, _ g: Generic<Int>, _ s: Sub, _ h: Hidden, _ c: Color, _ k: Card, _ e: Elsewhere, _ l: Loose) -> [Bool] {
            var all: [Bool] = []
            all.append(i < i) // ror cbr: through a protocol
            all.append(f < f) // ror cbr: an extension in another file
            all.append(g < g) // ror: a conditional conformance
            all.append(s == s) // ror: through a superclass
            all.append(h < h) // ror cbr: a private type
            all.append(c == c) // ror: an enum without a written conformance
            all.append(k < k) // ror: an operator of a protocol extension
            all.append(e < e) // ror: a free operator in another file
            all.append(l < l) // none: Codable gives no comparison
            return all
        }
        """
        let other = """
        extension Far: Comparable {}
        func >= (l: Elsewhere, r: Elsewhere) -> Bool { true }
        """
        let sources = directory.appendingPathComponent("Two")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        let mutated = sources.appendingPathComponent("A.swift")
        let notMutated = sources.appendingPathComponent("B.swift")
        try source.write(to: mutated, atomically: true, encoding: .utf8)
        try other.write(to: notMutated, atomically: true, encoding: .utf8)

        let storePath = directory.appendingPathComponent("TwoStore").path
        XCTAssertEqual(
            try compilerErrors([mutated, notMutated], arguments: ["-c", "-index-store-path", storePath], directory: sources),
            ""
        )
        let library = try XCTUnwrap(IndexStoreLibrary(toolchain: toolchain))
        let store = try IndexStore(path: storePath, library: library)
        let index = LoadSymbolIndex.index(
            of: store,
            files: [mutated.path],
            projectDirectory: sources.path,
            demangle: SwiftDemangler(toolchain: toolchain).demangle
        )

        for (id, name) in [(MutationOperator.Id.ror, "ror"), (.cbr, "cbr")] {
            let code = Parser.parse(source: source)
            let visitor = id.visitor(nil, SourceCodeInfo(path: mutated.path, code: code), [])
            visitor.symbolIndex = index
            visitor.walk(code)
            let lines = source.components(separatedBy: "\n")
            let found = Set(visitor.schemataMappings.mutationSchemata.map { lines[$0.position.line - 1] })
            let expected = Set(lines.filter { line in
                guard let marker = line.range(of: "// ") else { return false }
                return line[marker.upperBound...].prefix { $0 != ":" }.split(separator: " ").contains(Substring(name))
            })
            XCTAssertEqual(found.sorted(), expected.sorted(), name)

            let mapping = [visitor.schemataMappings].mergeByFilePath().numberedMutants().first
            let rewritten = MuterRewriter(try XCTUnwrap(mapping)).rewrite(code).description
            let file = directory.appendingPathComponent("Rewritten\(name).swift")
            try rewritten.write(to: file, atomically: true, encoding: .utf8)
            XCTAssertEqual(try compilerErrors([file, notMutated], arguments: ["-typecheck"], directory: sources), "", rewritten)
        }
    }

    // MARK: - Helpers

    private func visitor(_ id: MutationOperator.Id, for code: SourceFileSyntax, index: SymbolIndex?) -> MuterVisitor {
        let visitor = id.visitor(nil, SourceCodeInfo(path: sourceFile.path, code: code), [])
        visitor.symbolIndex = index
        return visitor
    }

    private func mutants(_ id: MutationOperator.Id, index: SymbolIndex?) -> [MutationSchema] {
        let code = Parser.parse(source: Self.fixture)
        let visitor = visitor(id, for: code, index: index)
        visitor.walk(code)
        return visitor.schemataMappings.mutationSchemata
    }

    /// The lines, as `number: text`, that have a mutant. Several lines have the same text.
    private func mutatedLines(_ id: MutationOperator.Id, index: SymbolIndex?) -> [String] {
        let lines = Self.fixture.components(separatedBy: "\n")
        return Set(mutants(id, index: index).map(\.position.line)).sorted().map {
            "\($0): \(lines[$0 - 1].trimmingCharacters(in: .whitespaces))"
        }
    }

    private func markedLines(_ name: String) -> [String] {
        Self.fixture.components(separatedBy: "\n").enumerated()
            .filter { _, line in
                guard let marker = line.range(of: "// ") else { return false }
                return line[marker.upperBound...].prefix { $0 != ":" }.split(separator: " ").contains(Substring(name))
            }
            .map { "\($0.offset + 1): \($0.element.trimmingCharacters(in: .whitespaces))" }
    }

    private func compilerErrors(_ file: URL) throws -> String {
        try compilerErrors([file], arguments: ["-typecheck"], directory: directory)
    }

    private func compilerErrors(_ files: [URL], arguments: [String], directory: URL) throws -> String {
        let process = Foundation.Process()
        #if os(macOS)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc"]
        #else
        process.executableURL = toolchain.tool("swiftc")
        process.arguments = []
        #endif
        process.arguments! += ["-parse-as-library", "-module-name", "Mutated"] + arguments + files.map(\.path)
        process.currentDirectoryURL = directory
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
