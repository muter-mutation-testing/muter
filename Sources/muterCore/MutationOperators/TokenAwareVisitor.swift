import SwiftSyntax

class TokenAwareVisitor: MuterVisitor {
    var tokensToDiscover = [TokenKind]()
    var oppositeOperatorMapping: [String: String] = [:]

    override func visit(_ node: BinaryOperatorExprSyntax) -> SyntaxVisitorContinueKind {
        let `operator` = node.operator
        // Outside a body (a stored property, a default parameter value, the top level of a file), the
        // mutant would wrap declarations in an `if` at the top level, which does not compile.
        guard node.isInsideABody,
              canMutateToken(`operator`),
              let oppositeOperator = oppositeOperator(for: `operator`.tokenKind),
              canMutate(node, to: oppositeOperator)
        else {
            return .visitChildren
        }

        let position = startLocation(for: node)
        let snapshot = MutationOperator.Snapshot(
            before: node.description.trimmed,
            after: oppositeOperator,
            description: "changed \(node.description.trimmed) to \(oppositeOperator)"
        )

        add(
            mutation: mutated(
                `operator`,
                using: oppositeOperator
            ),
            with: node,
            at: position,
            snapshot: snapshot
        )

        return super.visit(node)
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        node.isInsideCompilerDirective
            ? .skipChildren
            : .visitChildren
    }

    /// Whether to add the mutant that changes the operator of `node` to `replacement`. An operator
    /// that needs more than the token to decide, such as the types of the operands, overrides it.
    func canMutate(_ node: BinaryOperatorExprSyntax, to replacement: String) -> Bool {
        true
    }

    private func oppositeOperator(for tokenKind: TokenKind) -> String? {
        guard case let .binaryOperator(`operator`) = tokenKind else {
            return nil
        }

        return oppositeOperatorMapping[`operator`]
    }

    private func canMutateToken(_ token: TokenSyntax) -> Bool {
        tokensToDiscover.contains(token.tokenKind) &&
            token.parent?.is(BinaryOperatorExprSyntax.self) == true
    }

    private func mutated(
        _ token: TokenSyntax,
        using operator: String
    ) -> Syntax {
        let tokenSyntax = TokenSyntax(
            .binaryOperator(`operator`),
            leadingTrivia: token.leadingTrivia,
            trailingTrivia: token.trailingTrivia,
            presence: .present
        )

        return Syntax(tokenSyntax)
    }

    override func transform(
        node: SyntaxProtocol,
        mutatedSyntax: SyntaxProtocol,
        at mutationRange: Range<String.Index>? = nil
    ) -> String {
        let codeBlockItemListSyntax = node.codeBlockItemListSyntax
        let codeBlockDescription = codeBlockItemListSyntax.description
        let utf8Offset = node.offsetInCodeBlockItemListSyntax(sourceCodeInfo)

        guard let nodePositionOffset = codeBlockDescription.convertToCharOffset(from: utf8Offset) else {
            return super.transform(node: node, mutatedSyntax: mutatedSyntax, at: mutationRange)
        }

        let nodeStartRange = codeBlockDescription.index(
            codeBlockDescription.startIndex,
            offsetBy: nodePositionOffset
        )

        // The range covers the original operator. The new one can be longer or shorter: a negated
        // comparison changes length (`>` becomes `<=`).
        let nodeEndRange = codeBlockDescription.index(
            codeBlockDescription.startIndex,
            offsetBy: nodePositionOffset + node.description.count
        )
        // muter:disable next-line SwapRangeOperator: `transform` takes a `Range`, so the mutant does not compile.
        let mutationRangeInCodeBlock = nodeStartRange ..< nodeEndRange

        return super.transform(
            node: node,
            mutatedSyntax: mutatedSyntax,
            at: mutationRangeInCodeBlock
        )
    }
}

private extension SyntaxProtocol {
    func offsetInCodeBlockItemListSyntax(_ sourceCode: SourceCodeInfo) -> Int {
        let nodePosition = mutationPosition(with: sourceCode)
        let codeBlockItemListSyntax = codeBlockItemListSyntax.mutationPosition(with: sourceCode)

        return nodePosition.utf8Offset - codeBlockItemListSyntax.utf8Offset
    }
}

private extension SequenceExprSyntax {
    var isInsideCompilerDirective: Bool {
        parent?.is(IfConfigClauseSyntax.self) == true
    }
}
