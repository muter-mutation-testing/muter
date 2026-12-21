@testable import muterCore
import SnapshotTesting
import SwiftSyntax
import TestingExtensions
import XCTest

final class RemoveSideEffectsOperatorTests: MuterTestCase {
    private lazy var sourceWithSideEffects = sourceCode(
        fromFileAt: "\(fixturesDirectory)/MutationExamples/SideEffect/sampleWithSideEffects.swift".platformNormalizedPath
    )!

    func test_visitor() throws {
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: sourceWithSideEffects
        )

        visitor.walk(sourceWithSideEffects.code)

        let actualSchemata = visitor.schemataMappings

        assertMutationPositions(
            actualSchemata, [
                MutationPosition(utf8Offset: 186, line: 10, column: 27),
                MutationPosition(utf8Offset: 423, line: 20, column: 62),
                MutationPosition(utf8Offset: 906, line: 39, column: 6),
                MutationPosition(utf8Offset: 80, line: 3, column: 27),
                MutationPosition(utf8Offset: 994, line: 44, column: 19),
                MutationPosition(utf8Offset: 1049, line: 48, column: 19),
                MutationPosition(utf8Offset: 1099, line: 52, column: 19),
                MutationPosition(utf8Offset: 1138, line: 56, column: 19),
            ]
        )
    }

    private func assertMutationPositions(
        _ actual: SchemataMutationMapping,
        _ expected: [MutationPosition],
        file: StaticString = #file,
        line: UInt = #line
    ) {
        let actualSorted = actual.mutationSchemata.map(\.position).sorted()
        let expectedSoted = expected.sorted()

        XCTAssertEqual(actualSorted, expectedSoted, file: file, line: line)
    }

    func test_rewriter() throws {
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: sourceWithSideEffects
        )

        visitor.walk(sourceWithSideEffects.code)

        let rewriter = MuterRewriter(visitor.schemataMappings).rewrite(sourceWithSideEffects.code)

        AssertSnapshot(formatCode(rewriter.description))
    }

    func test_sideEffectsInDoStatement() throws {
        let source = try sourceCode(
            """
            static func validate(_ type: ParsableArguments.Type, parent: InputKey?) -> ParsableArgumentsValidatorError? {
              let argumentKeys: [InputKey] = Mirror(reflecting: type.init())
                .children
                .compactMap { child in
                  guard
                    let codingKey = child.label,
                    let _ = child.value as? ArgumentSetProvider
                    else { return nil }

                  // Property wrappers have underscore-prefixed names
                  return InputKey(name: codingKey, parent: parent)
              }
              guard argumentKeys.count > 0 else {
                return nil
              }
              do {
                let _ = try type.init(from: Validator(argumentKeys: argumentKeys))
                return InvalidDecoderError(type: type)
              } catch let result as Validator.ValidationResult {
                switch result {
                case .missingCodingKeys(let keys):
                  return MissingKeysError(missingCodingKeys: keys)
                case .success:
                  return nil
                }
              } catch {
                fatalError("Unexpected validation error: error")
              }
            }
            """
        )
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: .init(path: "/path/to/file", code: source)
        )

        visitor.walk(source)

        let rewriter = MuterRewriter(visitor.schemataMappings).rewrite(source)

        AssertSnapshot(formatCode(rewriter.description))
    }

    // MARK: - Nested code block regression (muter#283)

    /// Proves that the schemata rewriter emits mutation switches at BOTH nesting
    /// levels when nested for loops each contain RemoveSideEffects targets.
    ///
    /// The bug: `SchemataMutationMapping` keys `CodeBlockItemListSyntax` nodes
    /// by `SyntaxIdentifier` (pointer + tree index). When `MuterRewriter`
    /// replaces an outer code block with a mutation switch, all inner nodes get
    /// new identities. The dictionary lookup for the inner code block then fails,
    /// silently dropping the inner mutation. At runtime the inner mutation's env
    /// var has no corresponding if-branch, so the original code always runs, tests
    /// pass, and muter reports a false "survived".
    func test_nestedForLoopsProduceMutationSwitchesAtBothLevels() throws {
        let source = try sourceCode(
            """
            func process(groups: [[String]]) {
                for group in groups {
                    sideEffect("outer")
                    for item in group {
                        sideEffect("inner")
                    }
                }
            }
            """
        )

        let sourceInfo = SourceCodeInfo(path: "/path/to/file", code: source)
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: sourceInfo
        )

        visitor.walk(source)

        let mappings = visitor.schemataMappings

        // The visitor must find two mutations:
        // 1. Removing sideEffect("outer") from the outer for body
        // 2. Removing sideEffect("inner") from the inner for body
        XCTAssertEqual(
            mappings.mutationSchemata.count, 2,
            "Visitor should register mutations at both nesting levels"
        )

        // Now rewrite and verify both mutation switches appear
        let rewritten = MuterRewriter(mappings).rewrite(source).description

        let mutationSwitchCount = rewritten
            .components(separatedBy: "\(MuterRewriter.environmentCacheName).activeMutant == ")
            .count - 1

        // There are 2 schemata so there must be 2 env-var checks in the
        // rewritten source — one for the outer mutation, one for the inner.
        XCTAssertEqual(
            mutationSwitchCount, 2,
            "Rewritten source must contain mutation switches at both nesting "
            + "levels. Found \(mutationSwitchCount) instead of 2. "
            + "This indicates the inner mutation switch was silently dropped "
            + "because the CodeBlockItemListSyntax identity changed when the "
            + "outer code block was rewritten."
        )

        // Additionally verify each specific schemata ID appears
        for schema in mappings.mutationSchemata {
            XCTAssertTrue(
                rewritten.contains("activeMutant == \(schema.id) "),
                "Rewritten source must contain a mutation switch for schemata "
                + "'\(schema.id)' but it was not found. The inner mutation was "
                + "silently dropped during rewriting."
            )
        }
    }

    // MARK: Closures (#117)

    private func removedStatements(in code: String) throws -> [String] {
        let source = try sourceCode(code)
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: SourceCodeInfo(path: "/path/to/file", code: source)
        )

        visitor.walk(source)

        return visitor.schemataMappings.mutationSchemata.map(\.snapshot.before).sorted()
    }

    func test_removesSideEffectsInsideAForEachClosure() throws {
        let removed = try removedStatements(in: """
        func configure(_ views: [Int: TextView]) {
            views.map { $0.value }.forEach {
                $0.enabledTextCheckingTypes = 0
                $0.setNeedsLayout()
                $0.configure(true)
            }
        }
        """)

        XCTAssertTrue(removed.contains("$0.setNeedsLayout()"), "\(removed)")
        XCTAssertTrue(removed.contains("$0.configure(true)"), "\(removed)")
    }

    func test_doesNotRemoveTheOnlyStatementOfAClosure() throws {
        // A one-statement closure can return that statement's value implicitly.
        let removed = try removedStatements(in: """
        func values(_ numbers: [Int]) -> [Int] {
            let doubled = numbers.map { compute($0) }
            return doubled
        }
        """)

        XCTAssertFalse(removed.contains("compute($0)"), "\(removed)")
    }

    func test_doesNotRemoveStatementsOfAClosureThatHasAGuard() throws {
        // `guard let` declares names that later statements use, so removing statements could break the build.
        let removed = try removedStatements(in: """
        func keys(_ children: [Child]) -> [Key] {
            children.compactMap { child in
                guard let label = child.label else { return nil }
                log(label)
                return Key(label)
            }
        }
        """)

        XCTAssertFalse(removed.contains("log(label)"), "\(removed)")
    }

    // A discarded result was found by searching the statement's text for `_ = `, so a declaration
    // whose string literal contained it was removed. Then `body` is undeclared, and one mutant that
    // does not compile fails the build of all of them.
    func test_doesNotRemoveADeclaration_whoseStringLiteralContainsADiscard() throws {
        let removed = try removedStatements(in: """
        func describe(_ value: Int) -> String {
            let body = "_ = \\(value); return true"
            record(value)
            _ = validate(value)
            let _ = check(value)
            return body
        }
        """)

        XCTAssertEqual(removed, ["_ = validate(value)", "let _ = check(value)", "record(value)"])
    }

    func test_doesNotRemoveADeclaration_afterACommentThatContainsADiscard() throws {
        let removed = try removedStatements(in: """
        func describe(_ value: Int) -> String {
            // _ = legacy(value)
            let body = format(value)
            record(value)
            return body
        }
        """)

        XCTAssertEqual(removed, ["record(value)"])
    }

    /// Each mutant's statement list, keyed by the statement it removes.
    private func remainingStatementsByRemoved(in code: String) throws -> [String: String] {
        let source = try sourceCode(code)
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: SourceCodeInfo(path: "/path/to/file", code: source)
        )

        visitor.walk(source)

        return Dictionary(
            visitor.schemataMappings.mutationSchemata.map { ($0.snapshot.before, $0.mutatedCode) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    // Statements were matched by their text, so removing one of two identical statements removed
    // both, and the block's two mutants were the same mutant.
    func test_removesOnlyItsOwnStatement_whenTheBlockRepeatsIt() throws {
        let source = try sourceCode("""
        func refresh(_ event: Event) {
            reload()
            log(event)
            reload()
        }
        """)
        let visitor = RemoveSideEffectsOperator.Visitor(
            sourceCodeInfo: SourceCodeInfo(path: "/path/to/file", code: source)
        )

        visitor.walk(source)

        let remaining = visitor.schemataMappings.mutationSchemata.map { $0.mutatedCode.trimmed.inlined }
        XCTAssertEqual(remaining.sorted(), ["log(event) reload()", "reload() log(event)", "reload() reload()"])
    }

    // Removing a statement also removed the line break before it, so a statement after it on the
    // same line, after a `;`, joined the line above. `prepare()notify()` does not compile, and one
    // mutant that does not compile fails the build of all of them.
    func test_keepsTheNextStatementOnItsOwnLine_whenTheRemovedOneSharedIt() throws {
        let remaining = try remainingStatementsByRemoved(in: """
        func refresh() {
            prepare()
            reload(); notify()
        }
        """)

        XCTAssertEqual(remaining["reload();"], "\n    prepare()\n    notify()")
    }

    // After a `//` comment, the joined statement became part of the comment.
    func test_keepsTheNextStatementOutOfAComment_whenTheRemovedOneSharedItsLine() throws {
        let remaining = try remainingStatementsByRemoved(in: """
        func refresh() {
            prepare() // note
            reload(); notify()
        }
        """)

        XCTAssertEqual(remaining["reload();"], "\n    prepare() // note\n    notify()")
    }

    func test_keepsTheNextStatementOnItsOwnLine_withCRLFLineEndings() throws {
        let remaining = try remainingStatementsByRemoved(
            in: ["func refresh() {", "    prepare()", "    reload(); notify()", "}"].joined(separator: "\r\n")
        )

        XCTAssertEqual(remaining["reload();"], "\r\n    prepare()\r\n    notify()")
    }

    // Only the statement right after the removed one moves.
    func test_movesOnlyTheNextStatement_whenALineHoldsThree() throws {
        let remaining = try remainingStatementsByRemoved(in: """
        func refresh() {
            prepare()
            load(); reload(); notify()
        }
        """)

        XCTAssertEqual(remaining["load();"], "\n    prepare()\n    reload(); notify()")
        XCTAssertEqual(remaining["reload();"], "\n    prepare()\n    load(); notify()")
    }
}
