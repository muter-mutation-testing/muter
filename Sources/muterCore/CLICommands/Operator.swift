import ArgumentParser
import Foundation
import Rainbow

public struct Operator: AsyncParsableCommand {

    public static let configuration = CommandConfiguration(
        commandName: "operator",
        abstract: "Describes a given mutation operator."
    )

    @Argument(
        help: """
            Available operators are: \(MutationOperator.Id.description)
            For all operators use: \("all".italic)
        """
    )
    var `operator`: String

    public init() {}

    public mutating func run() async throws {
        if `operator`.trimmed == "all" {
            return print(MutationOperator.Id.allCases.map(\.documentation).joined(separator: "\n\n"))
        }

        guard let mutationOperator = MutationOperator.Id(rawValue: `operator`) else {
            throw MuterError.literal(reason: MutationOperator.Id.description)
        }

        print(mutationOperator.documentation)
    }
}

extension MutationOperator.Id {
    var documentation: String {
        switch self {
        case .logicalOperator:
            return """

            \("Change Logical Connector".bold)

            The \(
                "change logical connector"
                    .italic
            ) operator will change conditional operators in your code based on this table:

            +-------------------+------------------+
            | Original Operator | Changed Operator |
            +-------------------+------------------+
            |        \(" && ".onCodeEscape)       |       \(" || ".onCodeEscape)       |
            \(
                """
                +-------------------+------------------+
                |        \(" || ".onCodeEscape)       |       \(" && ".onCodeEscape)       |
                +-------------------+------------------+
                """.onCodeBlock
            )

            The purpose of this operator is to highlight how your tests respond to changes in logic.
            A well-engineered test suite will be able to fail clearly in response to different logical constraints.

            \("Mutating a Logical".bold) \("AND".bold.italic)

            \(
                """
                \("func".asKeyword) \("isValidPassword".asDeclaration)(\("_".asDeclaration) text: \("String"
                    .asTypeDeclaration), \("_".asDeclaration) repeatedText: \("String".asTypeDeclaration) \("->"
                    .asKeyword) \("Bool".asTypeDeclaration) {
                    \("let".asKeyword) meetsMinimumLength \("=".asKeyword) text.\("count".asTypeDeclaration) \(">="
                    .asKeyword) \("8".asTypeDeclaration)
                    \("let".asKeyword) passwordsMatch \("=".asKeyword) repeatedText \("==".asKeyword) text
                    \("return".asKeyword) meetsMinimumLength \("&&".asKeyword) passwordsMatch
                }
                """
                    .onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) \("isValidPassword".asDeclaration)(\("_".asDeclaration) text: \("String"
                    .asTypeDeclaration), \("_".asDeclaration) repeatedText: \("String".asTypeDeclaration) \("->"
                    .asKeyword) \("Bool".asTypeDeclaration) {
                    \("let".asKeyword) meetsMinimumLength \("=".asKeyword) text.\("count".asTypeDeclaration) \(">="
                    .asKeyword) \("8".asTypeDeclaration)
                    \("let".asKeyword) passwordsMatch \("=".asKeyword) repeatedText \("==".asKeyword) text
                    \("return".asKeyword) meetsMinimumLength \("||".asKeyword) passwordsMatch
                }
                """
                    .onCodeBlock
            )

            """
        case .removeSideEffects:
            return """

            \("Remove Side Effects".bold)

            The \("remove side effects".italic) operator will remove code it determines is causing a side effect.
            It will determine your code is causing a side effect based on a few rules:
                • A line contains a function call which is explicitly discarding a return result.
                • A line contains a function call and doesn't save the result of the function call into a named variable or constant (i.e. a line implicitly discards a return result or doesn't produce one).
                • A line does not contain a call to \("print".onCodeEscape), \("exit".onCodeEscape), \("fatalError"
                .onCodeEscape),\("abort".onCodeEscape), or any function listed in \("muter.conf.yml"
                .onCodeEscape) under the \("excludeCalls".onCodeEscape) key.
            The purpose of this operator is to highlight how your tests respond to the absence of expected side effects.

            \("Mutating an explicitly discarded return result".bold)

            \(
                """
                \("func".asKeyword) initialize() {
                    \("_".asTypeDeclaration) \("=".asKeyword) \("self".asTypeDeclaration).view
                    view.results \("=".asKeyword) \("self".asTypeDeclaration).results
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) initialize() {
                    view.results \("=".asKeyword) \("self".asTypeDeclaration).results
                }
                """.onCodeBlock
            )

            \("Mutating a void function call".bold)

            \(
                """
                \("func".asKeyword) \("update".asDeclaration)(\("email".asDeclaration): \("String"
                    .asTypeDeclaration), \("for".asDeclaration) userId: \("String".asTypeDeclaration) {
                    \("var".asKeyword) userRecord = \("record".asTypeDeclaration)(\("for".asTypeDeclaration): userId)
                    userRecord.email \("=".asKeyword) email
                    database.\("persist".asTypeDeclaration)(userRecord)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) \("update".asDeclaration)(\("email".asDeclaration): \("String"
                    .asTypeDeclaration), \("for".asDeclaration) userId: \("String".asTypeDeclaration) {
                    \("var".asKeyword) userRecord = \("record".asTypeDeclaration)(\("for".asTypeDeclaration): userId)
                    userRecord.email \("=".asKeyword) email
                }
                """.onCodeBlock
            )
            """
        case .ror:
            return """

            \("Relational Operator Replacement".bold)

            The \(
                "relational operator replacement"
                    .italic
            ) operator will negate conditional operators in your code based on this table:

            +-------------------+------------------+
            | Original Operator | Changed Operator |
            +-------------------+------------------+
            |       \(" == ".onCodeEscape)        |       \(" != ".onCodeEscape)      |
            \(
                """
                +-------------------+-----------------+
                |       \(" != ".onCodeEscape)        |       \(" == ".onCodeEscape)      |
                +-------------------+-----------------+
                """.onCodeBlock
            )
            |       \(" >= ".onCodeEscape)        |       \(" < ".onCodeEscape)       |
            \(
                """
                +-------------------+-----------------+
                |       \(" <= ".onCodeEscape)        |       \(" > ".onCodeEscape)       |
                +-------------------+-----------------+
                """.onCodeBlock
            )
            |       \(" > ".onCodeEscape)         |       \(" <= ".onCodeEscape)      |
            \(
                """
                +-------------------+-----------------+
                |       \(" < ".onCodeEscape)         |       \(" >= ".onCodeEscape)      |
                +-------------------+-----------------+
                """.onCodeBlock
            )


            The purpose of this operator is to highlight how your tests respond to changes in branching logic.
            A well-engineered test suite will be able to fail clearly in response to code taking a different branch than it expected.

            \("Mutating an equality check".bold)

            \(
                """
                \("if".asKeyword) myValue == \("50".asTypeDeclaration) {
                    \("// something happens here".asComment)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("if".asKeyword) myValue != \("50".asTypeDeclaration) {
                    \("// something happens here".asComment)
                }
                """.onCodeBlock
            )
            """
        case .aor:
            return """

            \("Arithmetic Operator Replacement".bold)

            The \("arithmetic operator replacement".italic) operator will change arithmetic operators in your code based on this table:

            +-------------------+------------------+
            | Original Operator | Changed Operator |
            +-------------------+------------------+
            |\("    +   and  +=    ".onCodeEscape)|\("   -   and  -=    ".onCodeEscape)|
            |\("    -   and  -=    ".onCodeEscape)|\("   +   and  +=    ".onCodeEscape)|
            |\("    *   and  *=    ".onCodeEscape)|\("   /   and  /=    ".onCodeEscape)|
            |\("    /   and  /=    ".onCodeEscape)|\("   *   and  *=    ".onCodeEscape)|
            +-------------------+------------------+

            The purpose of this operator is to find calculations that the tests do not check.
            It uses the type information of the index store, so it changes an operator only when it is the arithmetic of a number type, such as \("Int".asTypeDeclaration) or \("Double".asTypeDeclaration), and the type also has the new operator.
            It leaves alone \("String".asTypeDeclaration) concatenation, operators of other types, and code that Muter has no index for.
            For an integer type, one operand must be a value that is known only at run time, such as a parameter, a property or the variable of a for loop, because the compiler rejects an overflow or a division by zero that it can compute at build time.

            \("Mutating a calculation".bold)

            \(
                """
                \("func".asKeyword) total(price: \("Int".asTypeDeclaration), shipping: \("Int".asTypeDeclaration)) -> \("Int".asTypeDeclaration) {
                    price + shipping
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) total(price: \("Int".asTypeDeclaration), shipping: \("Int".asTypeDeclaration)) -> \("Int".asTypeDeclaration) {
                    price - shipping
                }
                """.onCodeBlock
            )

            """
        case .cbr:
            return """

            \("Conditional Boundary Replacement".bold)

            The \("conditional boundary replacement".italic) operator will move the boundary of comparisons in your code based on this table:

            +-------------------+------------------+
            | Original Operator | Changed Operator |
            +-------------------+------------------+
            |\("         <         ".onCodeEscape)|\("        <=        ".onCodeEscape)|
            |\("         <=        ".onCodeEscape)|\("        <         ".onCodeEscape)|
            |\("         >         ".onCodeEscape)|\("        >=        ".onCodeEscape)|
            |\("         >=        ".onCodeEscape)|\("        >         ".onCodeEscape)|
            +-------------------+------------------+

            The purpose of this operator is to find off-by-one gaps in conditions.
            Tests that never check the case where both values are equal will not notice the change.
            It uses the type information of the index store, so it changes a comparison only when its type also has the new operator.
            It leaves alone the operators of packages, and code that Muter has no index for.

            \("Mutating a boundary".bold)

            \(
                """
                \("if".asKeyword) count > \("10".asTypeDeclaration) {
                    \("// something happens here".asComment)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("if".asKeyword) count >= \("10".asTypeDeclaration) {
                    \("// something happens here".asComment)
                }
                """.onCodeBlock
            )

            """
        case .swapRangeOperator:
            return """

            \("Swap Range Operator".bold)

            The \("swap range operator".italic) operator will change range operators in your code based on this table:

            +-------------------+------------------+
            | Original Operator | Changed Operator |
            +-------------------+------------------+
            |\("        ...        ".onCodeEscape)|\("       ..<        ".onCodeEscape)|
            |\("        ..<        ".onCodeEscape)|\("       ...        ".onCodeEscape)|
            +-------------------+------------------+

            The purpose of this operator is to find off-by-one gaps at the end of a range.
            Tests that never reach the last element of a range will not notice the change.
            Ranges outside a function, closure or accessor body (for example, a stored property's value) are not changed.

            \("Mutating a range".bold)

            \(
                """
                \("for".asKeyword) page \("in".asKeyword) 1\("...".asKeyword)pageCount {
                    load(page)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("for".asKeyword) page \("in".asKeyword) 1\("..<".asKeyword)pageCount {
                    load(page)
                }
                """.onCodeBlock
            )

            """
        case .swapBooleanLiteral:
            return """

            \("Swap Boolean Literal".bold)

            The \("swap boolean literal".italic) operator will change boolean literals in your code based on this table:

            +-------------------+------------------+
            | Original Literal  | Changed Literal  |
            +-------------------+------------------+
            |\("       true        ".onCodeEscape)|\("      false       ".onCodeEscape)|
            |\("       false       ".onCodeEscape)|\("      true        ".onCodeEscape)|
            +-------------------+------------------+

            The purpose of this operator is to show whether your tests check a value, not only that it is set.
            Removing a line that sets a value its default already has goes unnoticed; swapping the literal does not.
            Literals outside a function, closure or accessor body (for example, a stored property's default value) are not changed.

            \("Mutating a boolean literal".bold)

            \(
                """
                \("func".asKeyword) \("enableSync".asDeclaration)() {
                    settings.isSyncEnabled = \("true".asKeyword)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) \("enableSync".asDeclaration)() {
                    settings.isSyncEnabled = \("false".asKeyword)
                }
                """.onCodeBlock
            )

            """
        case .swapTernary:
            return """

            \("Swap Ternary".bold)

            The \("swap ternary".italic) operator will swap ternary operators in your code based on this table:

            +---------------------------------------------+---------------------------------------------+
            |              Original Operator              |               Changed Operator              |
            +---------------------------------------------+---------------------------------------------+
            |\(
                " <condition> ? <expression1> : <expression2> "
                    .onCodeEscape
            )|\(" <condition> ? <expression2> : <expression1> ".onCodeEscape)|
            +---------------------------------------------+---------------------------------------------+

            The purpose of this operator is to highlight how your tests respond to changes in logic.
            A well-engineered test suite will be able to fail clearly in response to different logical constraints.

            \("Mutating a ternary expression".bold)

            \(
                """
                \("func".asKeyword) \("stringify".asDeclaration)(\("_".asDeclaration) a: \("Bool"
                    .asTypeDeclaration) \("->".asKeyword) \("String".asTypeDeclaration) {
                    \("return".asKeyword) a \("?".asKeyword) \("\"true\"".asTypeDeclaration) : \("\"false\""
                    .asTypeDeclaration)
                }
                """.onCodeBlock
            )

            becomes

            \(
                """
                \("func".asKeyword) \("stringify".asDeclaration)(\("_".asKeyword) a: \("Bool".asTypeDeclaration) \("->"
                    .asKeyword) \("String".asTypeDeclaration) {
                    \("return".asKeyword) a \("?".asKeyword) \("\"false\"".asTypeDeclaration) : \("\"true\""
                    .asTypeDeclaration)
                }
                """.onCodeBlock
            )

            """
        }
    }
}

private extension String {
    var asKeyword: String {
        hex("#FF7B72")
    }

    var asDeclaration: String {
        hex("#D2A8FE")
    }

    var asTypeDeclaration: String {
        hex("#79C0FF")
    }

    var onCodeEscape: String {
        onHex("#343940")
    }

    var onCodeBlock: String {
        onHex("#161B22")
    }

    var asComment: String {
        hex("#50575F")
    }
}
