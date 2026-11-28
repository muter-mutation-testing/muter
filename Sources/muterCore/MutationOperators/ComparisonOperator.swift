import Foundation
import SwiftParser
import SwiftSyntax

/// What the index store tells about the type of a comparison, such as `<` for `Int`: whether the
/// type also has another comparison operator. A mutant with an operator that the type does not
/// have does not compile, and all mutants build together.
enum ComparisonOperator {
    static let ordering: Set = ["<", "<=", ">", ">="]
    static let equality: Set = ["==", "!="]

    /// The modules whose comparable types have all the comparison operators.
    private static let systemModules: Set = ["Swift", "Foundation", "CoreFoundation", "CoreGraphics"]

    private static let comparable = "s:SL"
    private static let equatable = "s:SQ"
    private static let hashable = "s:SH"

    /// Whether the type of the comparison `symbol` also has `replacement`:
    /// - `true` when the operator comes from `Comparable` or `Equatable`, or from a type of the
    ///   system, or when the project type conforms to the protocol that gives `replacement`, or
    ///   defines it.
    /// - `false` when the indexed code defines the operator and its type, and the type has no
    ///   `replacement`.
    /// - `nil` when the index cannot tell, such as for an operator of a package.
    static func typeHas(
        _ replacement: String,
        symbol: IndexSymbol,
        operator: String,
        index: SymbolIndex
    ) -> Bool? {
        guard let signature = index.signature(of: symbol) else {
            return nil
        }

        guard index.defines(symbol) else {
            return isFromTheSystem(signature) ? true : nil
        }

        // The project's `>=` takes the same operands and gives the same result, as a member of
        // the type or as a free function: `(Fixture.Point, Fixture.Point) -> Swift.Bool`.
        guard let operands = operandsAndResult(of: signature) else {
            return nil
        }
        let definesReplacement = index.definedSymbols(named: "\(replacement)(_:_:)").contains {
            index.signature(of: $0).flatMap(operandsAndResult(of:)) == operands
                && index.definition(of: $0).map(isVisibleOutsideItsFile) == true
        }
        if definesReplacement {
            return true
        }

        guard let type = index.parentType(of: symbol) ?? operandType(in: signature, index: index) else {
            return nil
        }

        // A protocol gives the other operators only for two operands of the type: `Comparable`
        // gives no `<=` for `Point < Int`.
        let protocols = ordering.contains(replacement) ? [comparable] : [equatable, hashable, comparable]
        if hasTwoOperandsOf(type, signature: signature),
           protocols.contains(where: { index.conforms(typeUSR: type.usr, toProtocolUSR: $0) }) {
            return true
        }

        return index.defines(usr: type.usr) ? false : nil
    }

    /// Whether code in other files can use the declaration. The index has no access levels, so
    /// Muter reads the declaration: a `private` or `fileprivate` one, or one in such a type or
    /// extension, does not count.
    private static func isVisibleOutsideItsFile(_ definition: IndexOccurrence) -> Bool {
        guard let source = try? String(contentsOfFile: definition.filePath, encoding: .utf8) else {
            return false
        }

        let file = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: definition.filePath, tree: file)
        let name = file.tokens(viewMode: .sourceAccurate).first {
            let location = $0.startLocation(converter: converter)
            return location.line == definition.line && location.column == definition.column
        }
        guard let name else {
            return false
        }

        var node: Syntax? = Syntax(name)
        while let current = node {
            if let modifiers = current.asProtocol(WithModifiersSyntax.self)?.modifiers,
               modifiers.contains(where: { [.keyword(.private), .keyword(.fileprivate)].contains($0.name.tokenKind) }) {
                return false
            }
            node = current.parent
        }
        return true
    }

    /// The part of the signature after the name: `(Fixture.Point, Fixture.Point) -> Swift.Bool`,
    /// with a generic clause first, if there is one.
    private static func operandsAndResult(of signature: String) -> Substring? {
        signature.range(of: " infix").map { signature[$0.upperBound...] }
    }

    /// Whether the two operands, such as `(Fixture.Point, Fixture.Point)`, both have the type
    /// `type`. A generic operator gives `false`.
    private static func hasTwoOperandsOf(_ type: IndexSymbol, signature: String) -> Bool {
        guard let tail = operandsAndResult(of: signature), tail.hasPrefix("("),
              let close = tail.firstIndex(of: ")")
        else {
            return false
        }

        let operands = tail[tail.index(after: tail.startIndex) ..< close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return operands.count == 2
            && operands[0] == operands[1]
            && operands[0].split(separator: ".").last.map(String.init) == type.name
    }

    /// The type of the first operand of a free operator function, such as `Same` for
    /// `Fixture.< infix(Fixture.Same, Fixture.Same) -> Swift.Bool`, when the indexed code defines
    /// exactly one type with that name. A generic or a tuple operand gives none.
    private static func operandType(in signature: String, index: SymbolIndex) -> IndexSymbol? {
        guard let start = signature.range(of: " infix(")?.upperBound else {
            return nil
        }

        let operand = signature[start...].prefix { $0 != "," && $0 != ")" }
        guard !operand.contains("<"), !operand.contains("("), let name = operand.split(separator: ".").last else {
            return nil
        }

        let types = index.definedSymbols(named: String(name)).filter(\.kind.isType)
        return types.count == 1 ? types.first : nil
    }

    /// `static Swift.Int.< infix(...)`, `static Swift.Comparable.<= infix(A, A)`,
    /// `static (extension in Swift):Swift.Comparable<...>.>= infix(A, A)`, `Swift.< infix((A, B), ...)`
    /// or `static Foundation.Date.< infix(...)`.
    private static func isFromTheSystem(_ signature: String) -> Bool {
        var rest = Substring(signature)
        if rest.hasPrefix("static ") {
            rest = rest.dropFirst("static ".count)
        }
        if rest.hasPrefix("(extension in "), let colon = rest.firstIndex(of: ":") {
            rest = rest[rest.index(after: colon)...]
        }
        if rest.hasPrefix("Swift.Comparable") || rest.hasPrefix("Swift.Equatable") {
            return true
        }

        let module = rest.prefix { $0 != "." }
        return systemModules.contains(String(module))
    }
}
