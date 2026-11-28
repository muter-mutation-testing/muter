import SwiftSyntax

enum ROROperator {
    class Visitor: TokenAwareVisitor {
        convenience init(
            configuration: MuterConfiguration? = nil,
            sourceCodeInfo: SourceCodeInfo,
            regionsWithoutCoverage: [Region] = []
        ) {
            self.init(
                configuration: configuration,
                sourceCodeInfo: sourceCodeInfo,
                mutationOperatorId: .ror,
                regionsWithoutCoverage: regionsWithoutCoverage
            )

            tokensToDiscover = [
                .binaryOperator("=="),
                .binaryOperator("!="),
                .binaryOperator(">="),
                .binaryOperator("<="),
                .binaryOperator("<"),
                .binaryOperator(">"),
            ]

            // Each comparison becomes its negation (#143). `a > b` becomes `a <= b`, not `a < b`:
            // the opposite direction would leave the case where both values are equal unchanged,
            // so tests that never check that boundary would not notice the mutant.
            oppositeOperatorMapping = [
                "==": "!=",
                "!=": "==",
                ">=": "<",
                "<=": ">",
                ">": "<=",
                "<": ">=",
            ]
        }

        /// With the index, a comparison of a project type changes only to an operator that the type
        /// has. A type can define `<` without `Comparable`, and then it has no `>=`. Without the
        /// index, or when the index cannot tell, every comparison changes.
        override func canMutate(_ node: BinaryOperatorExprSyntax, to replacement: String) -> Bool {
            guard let symbolIndex, let symbol = referencedSymbol(at: node.operator) else {
                return true
            }

            return ComparisonOperator.typeHas(
                replacement,
                symbol: symbol,
                operator: node.operator.text,
                inFile: sourceCodeInfo.path,
                index: symbolIndex
            ) != false
        }
    }
}
