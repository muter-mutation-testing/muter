import Foundation
import SwiftSyntax

enum MutationSwitch {
    static func apply(
        mutationSchemata: MutationSchemata,
        with originalSyntax: CodeBlockItemListSyntax
    ) -> CodeBlockItemListSyntax {
        guard !mutationSchemata.isEmpty else {
            return originalSyntax
        }

        var schemata = mutationSchemata
        let firstSchema = schemata.removeFirst()

        var previousElseBody = IfExprSyntax.ElseBody(
            CodeBlockSyntax(
                statements: originalSyntax,
                rightBrace: closingBrace(of: originalSyntax, trivia: originalSyntax.leadingTrivia)
            )
        )

        for schema in schemata {
            let syntaxMutation = schema.syntaxMutation
            let elseBody = IfExprSyntax.ElseBody(
                IfExprSyntax(
                    ifKeyword: .keyword(.if)
                        .withTrailingTrivia(.spaces(1))
                        .withLeadingTrivia(previousElseBody.leadingTrivia),
                    conditions: buildSchemataCondition(
                        withId: schema.id
                    ),
                    body: CodeBlockSyntax(
                        statements: syntaxMutation,
                        rightBrace: closingBrace(of: syntaxMutation, trivia: syntaxMutation.leadingTrivia)
                    ),
                    elseKeyword: .keyword(.else)
                        .withTrailingTrivia(.spaces(1))
                        .withLeadingTrivia(.spaces(1)),
                    elseBody: previousElseBody
                )
            )

            previousElseBody = elseBody
        }

        let outterIfStatement = IfExprSyntax(
            ifKeyword: .keyword(.if)
                .withTrailingTrivia(.spaces(1))
                .withLeadingTrivia(originalSyntax.leadingTrivia),
            conditions: buildSchemataCondition(
                withId: firstSchema.id
            ),
            body: CodeBlockSyntax(
                statements: firstSchema.syntaxMutation,
                rightBrace: closingBrace(of: firstSchema.syntaxMutation, trivia: originalSyntax.leadingTrivia)
            ),
            elseKeyword: .keyword(.else)
                .withTrailingTrivia(.spaces(1))
                .withLeadingTrivia(.spaces(1)),
            elseBody: previousElseBody
        )

        return CodeBlockItemListSyntax([
            CodeBlockItemSyntax(item: .init(outterIfStatement))
        ])
    }

    /// The `}` that closes a branch holding `statements`.
    ///
    /// `trivia` has no line break when the first statement shares its line with the `{` or `case:` that
    /// opens the block, so the brace lands at the end of the branch's last line. That has to stay so inside
    /// a one-line string interpolation, where a line break doesn't compile. But after a `//` comment the
    /// brace becomes part of the comment, and after `#endif` or `#sourceLocation(...)` it is an extra token,
    /// so in those cases alone a line break goes first.
    private static func closingBrace(
        of statements: CodeBlockItemListSyntax,
        trivia: Trivia
    ) -> TokenSyntax {
        guard endsInLineCommentOrDirective(statements), !startsWithLineBreak(trivia) else {
            return .rightBraceToken().withLeadingTrivia(trivia)
        }
        return .rightBraceToken().withLeadingTrivia(.newline + trivia)
    }

    private static func endsInLineCommentOrDirective(_ statements: CodeBlockItemListSyntax) -> Bool {
        guard let lastToken = statements.lastToken(viewMode: .sourceAccurate) else {
            return false
        }
        let endsInLineComment = lastToken.trailingTrivia.contains { piece in
            switch piece {
            case .lineComment, .docLineComment: true
            default: false
            }
        }
        return endsInLineComment
            || lastToken.tokenKind == .poundEndif
            || lastToken.parent?.is(PoundSourceLocationSyntax.self) == true
    }

    /// Only these end a `//` comment. A form feed or vertical tab counts as a newline to swift-syntax,
    /// but the comment runs on past it.
    private static func startsWithLineBreak(_ trivia: Trivia) -> Bool {
        switch trivia.first {
        case .newlines, .carriageReturns, .carriageReturnLineFeeds: true
        default: false
        }
    }

    /// `__SwiftMutator.activeMutant == <id>`. `activeMutant` is the number in `MUTER_ACTIVE_MUTANT`,
    /// read once for each file (see `MuterRewriter`), so each check is one integer compare.
    private static func buildSchemataCondition(
        withId id: Int
    ) -> ConditionElementListSyntax {
        ConditionElementListSyntax([
            ConditionElementSyntax(
                condition: ConditionElementSyntax.Condition(
                    SequenceExprSyntax(
                        elements: ExprListSyntax([
                            ExprSyntax(
                                MemberAccessExprSyntax(
                                    base: DeclReferenceExprSyntax(
                                        baseName: .identifier(MuterRewriter.environmentCacheName)
                                    ),
                                    declName: DeclReferenceExprSyntax(
                                        baseName: .identifier("activeMutant")
                                    )
                                )
                            ),
                            ExprSyntax(
                                BinaryOperatorExprSyntax(
                                    operator: .binaryOperator("==")
                                        .withLeadingTrivia(.spaces(1))
                                        .withTrailingTrivia(.spaces(1))
                                )
                            ),
                            ExprSyntax(
                                IntegerLiteralExprSyntax(
                                    literal: .integerLiteral(String(id))
                                        .withTrailingTrivia(.spaces(1))
                                )
                            ),
                        ])
                    )
                ),
                trailingComma: nil
            ),
        ])
    }
}
