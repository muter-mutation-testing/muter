import SwiftSyntax

/// Moves the boundary of a comparison: `<` becomes `<=`, and `>` becomes `>=`, and back. An
/// off-by-one in a condition is a common mistake, and tests that never check the equal values do
/// not notice it. Relational Operator Replacement negates the comparison, so it does not find this.
///
/// All mutants build together, so a mutant that does not compile stops the whole run. This
/// operator mutates only when the index store shows that the type of the comparison has the new
/// operator: a type of the system, `Comparable`, or a project type that conforms to `Comparable`
/// or defines the operator. It leaves alone the operators of packages, and code without an index.
enum ConditionalBoundaryReplacement {
    static let replacements = [
        "<": "<=",
        "<=": "<",
        ">": ">=",
        ">=": ">",
    ]

    final class Visitor: TokenAwareVisitor {
        convenience init(
            configuration: MuterConfiguration? = nil,
            sourceCodeInfo: SourceCodeInfo,
            regionsWithoutCoverage: [Region] = []
        ) {
            self.init(
                configuration: configuration,
                sourceCodeInfo: sourceCodeInfo,
                mutationOperatorId: .cbr,
                regionsWithoutCoverage: regionsWithoutCoverage
            )

            tokensToDiscover = replacements.keys.sorted().map { .binaryOperator($0) }
            oppositeOperatorMapping = replacements
        }

        override func canMutate(_ node: BinaryOperatorExprSyntax, to replacement: String) -> Bool {
            guard let symbolIndex, let symbol = referencedSymbol(at: node.operator) else {
                return false
            }

            return ComparisonOperator.typeHas(
                replacement,
                symbol: symbol,
                operator: node.operator.text,
                inFile: sourceCodeInfo.path,
                index: symbolIndex
            ) == true
        }
    }
}
