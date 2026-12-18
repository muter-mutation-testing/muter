@testable import muterCore
import SwiftParser
import TestingExtensions
import XCTest

final class MuterVisitorTests: MuterTestCase {
    private lazy var samplePath = "\(fixturesDirectory)/MutationExamples/sampleWithDisabledCode.swift"

    override func tearDownWithError() throws {
        try super.tearDownWithError()

        try? FileManager.default.removeItem(atPath: samplePath)
    }

    func test_shouldIgnoreSkippedLines() throws {
        FileManager.default.createFile(
            atPath: samplePath,
            contents: sampleWithDisabledMutations.data(using: .utf8)
        )

        let sourceCode = try XCTUnwrap(PrepareSourceCode().prepareSourceCode(samplePath))
        let mappings = generateSchemataMappings(
            for: sourceCode.source,
            changes: sourceCode.changes
        )

        XCTAssertEqual(mappings.count, 1)

        // Only the first f() is mutated: RemoveSideEffects and SwapBooleanLiteral on its `true`.
        XCTAssertEqual(mappings.first?.mutationSchemata.count, 2)
    }

    func test_shouldIgnoreComplexDisablingRules() throws {
        FileManager.default.createFile(
            atPath: samplePath,
            contents: sampleWithComplexDisableRules.data(using: .utf8)
        )

        let sourceCode = try XCTUnwrap(PrepareSourceCode().prepareSourceCode(samplePath))
        let mappings = generateSchemataMappings(
            for: sourceCode.source,
            changes: sourceCode.changes
        )

        XCTAssertEqual(mappings.count, 1)

        let ids = mappings.first?.mutationSchemata.map(\.mutationOperatorId)
        XCTAssertEqual(
            ids,
            [.ror, .removeSideEffects, .swapBooleanLiteral, .swapTernary]
        )
    }

    func test_shouldIgnoreTopLevelDisable() throws {
        FileManager.default.createFile(
            atPath: samplePath,
            contents: sampleWithTopLevelDisable.data(using: .utf8)
        )

        let sourceCode = try XCTUnwrap(PrepareSourceCode().prepareSourceCode(samplePath))
        let mappings = generateSchemataMappings(
            for: sourceCode.source,
            changes: sourceCode.changes
        )

        XCTAssertTrue(mappings.isEmpty)
    }

    func test_ignoreRegionsWithoutCoverage() throws {
        let source = try sourceCode("""
        import Foundation

        public func foo(_ a: Bool, _ b: Bool) -> Bool {
            if a && b {
                return a == b
            }

            return true
        }
        """)

        let mappings = generateSchemataMappings(
            for: .init(path: "/path/to/file", code: source),
            changes: .null,
            regionsWithoutCoverage: [
                .make(
                    lineStart: 4,
                    columnStart: 15,
                    lineEnd: 6,
                    columnEnd: 6
                ),
            ]
        )

        // The uncovered region is the `if` body, so `a == b` inside it is skipped. The condition
        // `a && b` on line 4 is outside the region and runs, so it is still mutated.
        let mutants = mappings.flatMap(\.mutationSchemata).map {
            "\($0.mutationOperatorId.rawValue)@\($0.position.line)"
        }
        XCTAssertEqual(mutants, ["ChangeLogicalConnector@4", "SwapBooleanLiteral@8"])
    }

    func test_ignoreEveryMutantInsideAnUncoveredFunction() throws {
        let source = try sourceCode("""
        import Foundation

        public func foo(_ a: Bool, _ b: Bool) -> Bool {
            if a && b {
                return a == b
            }

            return true
        }
        """)

        let mappings = generateSchemataMappings(
            for: .init(path: "/path/to/file", code: source),
            changes: .null,
            regionsWithoutCoverage: [
                .make(
                    lineStart: 3,
                    columnStart: 47,
                    lineEnd: 9,
                    columnEnd: 2
                ),
            ]
        )

        XCTAssertTrue(mappings.isEmpty)
    }

    func test_ignoreRemovedLinesInsideAnUncoveredFunction() throws {
        let source = try sourceCode("""
        func foo() {
            log()
            save()
        }
        """)

        // RemoveSideEffects adds its mutants at the function, which starts outside the body's region.
        let mappings = generateSchemataMappings(
            for: .init(path: "/path/to/file", code: source),
            changes: .null,
            regionsWithoutCoverage: [
                .make(
                    lineStart: 1,
                    columnStart: 12,
                    lineEnd: 4,
                    columnEnd: 2
                ),
            ]
        )

        XCTAssertTrue(mappings.isEmpty)
    }

    func test_ignoreRemovedLinesInsideAnUncoveredGuardBody() throws {
        let source = try sourceCode("""
        func foo(_ a: Bool) -> Bool {
            guard a else {
                log()
                return false
            }

            return true
        }
        """)

        let mappings = generateSchemataMappings(
            for: .init(path: "/path/to/file", code: source),
            changes: .null,
            regionsWithoutCoverage: [
                .make(
                    lineStart: 2,
                    columnStart: 18,
                    lineEnd: 5,
                    columnEnd: 6
                ),
            ]
        )

        let mutants = mappings.flatMap(\.mutationSchemata).map {
            "\($0.mutationOperatorId.rawValue)@\($0.position.line)"
        }
        XCTAssertEqual(mutants, ["SwapBooleanLiteral@7"])
    }

    func test_ignoreAnOperatorInAnUncoveredRightHandSide() throws {
        let source = try sourceCode("""
        func foo(_ a: Bool, _ b: Int) -> Bool {
            return a && b > 0
        }
        """)

        // The right-hand side of `&&` has a region of its own, which no syntax node around `>` matches.
        let mappings = generateSchemataMappings(
            for: .init(path: "/path/to/file", code: source),
            changes: .null,
            regionsWithoutCoverage: [
                .make(
                    lineStart: 2,
                    columnStart: 17,
                    lineEnd: 2,
                    columnEnd: 22
                ),
            ]
        )

        let mutants = mappings.flatMap(\.mutationSchemata).map {
            "\($0.mutationOperatorId.rawValue)@\($0.position.line)"
        }
        XCTAssertEqual(mutants, ["ChangeLogicalConnector@2"])
    }
}

private let sampleWithComplexDisableRules =
    """
        import Foundation

        // muter:disable
        func f() {
            doSomething(testableSideEffect: true)
        }

        // muter:enable
        func f() {
            doSomething(testableSideEffect: false)
        }

        // muter:disable
        struct IgnoreMe {

            func f() -> Bool {
                // muter:enable
                let b = a == 5
                // muter:disable
                let e = a != 1
                // muter:enable
                return a ? "true" : "false"
            }
        }
    """

private let sampleWithDisabledMutations =
    """
    import Foundation

    func f() {
        doSomething(testableSideEffect: true)
    }

    // muter:disable
    func f() {
        doSomething(testableSideEffect: false)
    }

    struct IgnoreMe {

        func f() {
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: false)
        }
    }
    """

private let sampleWithTopLevelDisable =
    """
    // muter:disable

    import Foundation

    func f() {
        doSomething(testableSideEffect: true)
    }

    func f() {
        doSomething(testableSideEffect: true)
        doSomething(testableSideEffect: false)
    }

    struct IgnoreMe {
        func f() {
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: true)
            doSomething(testableSideEffect: false)
        }
    }

    """
