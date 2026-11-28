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

    /// Whether the type of the comparison `symbol`, in the file `filePath`, also has `replacement`:
    /// - `true` when the operator comes from a module of the system, or when the project type
    ///   conforms to the protocol that gives `replacement`, or defines a `replacement` that the
    ///   comparison can use.
    /// - `false` when the indexed code defines the operator and its type, and the type has no
    ///   `replacement`.
    /// - `nil` when the index cannot tell, such as for an operator of a package.
    static func typeHas(
        _ replacement: String,
        symbol: IndexSymbol,
        operator: String,
        inFile filePath: String,
        index: SymbolIndex
    ) -> Bool? {
        guard let signature = index.signature(of: symbol) else {
            return nil
        }

        // A package can extend `Int` with an operator, which then reads
        // `static (extension in Pkg):Swift.Int.< infix(...)`: its module is `Pkg`.
        guard index.defines(symbol) else {
            return systemModules.contains(SymbolIndex.module(of: signature)) ? true : nil
        }

        // The project's `>=` takes the same operands and gives the same result, as a member of
        // the type or as a free function: `(Fixture.Point, Fixture.Point) -> Swift.Bool`.
        guard let operands = operandsAndResult(of: signature) else {
            return nil
        }
        let definesReplacement = index.definedSymbols(named: "\(replacement)(_:_:)").contains { candidate in
            guard let candidateSignature = index.signature(of: candidate),
                  operandsAndResult(of: candidateSignature) == operands,
                  let definition = index.definition(of: candidate)
            else {
                return false
            }
            return isVisible(
                definition,
                signature: candidateSignature,
                fromFile: filePath,
                besideOperatorIn: SymbolIndex.module(of: signature),
                index: index
            )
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

    // MARK: - Signatures

    /// The part of the signature after the name: `(Fixture.Point, Fixture.Point) -> Swift.Bool`,
    /// with a generic clause first, if there is one. A `private` or `fileprivate` operator reads
    /// `static Fixture.Point.(<= infix in _E47...)(Fixture.Point, Fixture.Point) -> Swift.Bool`.
    private static func operandsAndResult(of signature: String) -> Substring? {
        if let discriminator = signature.range(of: " infix in "),
           let close = signature[discriminator.upperBound...].firstIndex(of: ")") {
            return signature[signature.index(after: close)...]
        }
        return signature.range(of: " infix").map { signature[$0.upperBound...] }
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

    // MARK: - Access

    /// Where code can use a declaration: the narrowest access level of the declaration and of the
    /// types and extensions around it.
    enum Reach: Int, Comparable {
        /// A `private` member. Only its type can use it, and Muter does not check that.
        case nowhere
        case file
        case module
        case everywhere

        static func < (lhs: Reach, rhs: Reach) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Whether the comparison in `filePath` can use the declaration. The index has no access
    /// levels, so Muter reads the declaration. A public declaration counts in the module of the
    /// original operator, which the comparison already uses, or in the module of the comparison:
    /// the file may not import another module.
    private static func isVisible(
        _ definition: IndexOccurrence,
        signature: String,
        fromFile filePath: String,
        besideOperatorIn operatorModule: String,
        index: SymbolIndex
    ) -> Bool {
        let module = SymbolIndex.module(of: signature)
        let fileModule = index.moduleName(ofFile: filePath)
        switch reach(of: definition) {
        case .everywhere:
            return module == operatorModule || module == fileModule
        case .module:
            return fileModule == module
        case .file:
            return index.isSameFile(definition.filePath, filePath)
        case .nowhere, nil:
            return false
        }
    }

    static func reach(of definition: IndexOccurrence) -> Reach? {
        guard let source = try? String(contentsOfFile: definition.filePath, encoding: .utf8) else {
            return nil
        }

        let file = Parser.parse(source: source)
        let converter = SourceLocationConverter(fileName: definition.filePath, tree: file)
        let name = file.tokens(viewMode: .sourceAccurate).first {
            let location = $0.startLocation(converter: converter)
            return location.line == definition.line && location.column == definition.column
        }
        guard let name else {
            return nil
        }

        var reach: Reach?
        var node = name.parent
        while let current = node {
            if current.is(DeclSyntax.self), let declaration = current.asProtocol(WithModifiersSyntax.self) {
                let ownReach = Self.reach(of: declaration.modifiers, isMember: current.enclosingDeclGroup != nil)
                    ?? defaultReach(of: current)
                reach = min(reach ?? .everywhere, ownReach)
            }
            node = current.parent
        }
        return reach
    }

    /// The reach of a declaration without an access modifier. An extension does not limit its
    /// members. A member of an extension with a modifier, such as `public extension`, gets the
    /// extension's access. Any other declaration is internal.
    private static func defaultReach(of declaration: Syntax) -> Reach {
        if declaration.is(ExtensionDeclSyntax.self) {
            return .everywhere
        }
        if let group = declaration.enclosingDeclGroup?.as(ExtensionDeclSyntax.self),
           let extensionReach = reach(of: group.modifiers, isMember: false) {
            return extensionReach
        }
        return .module
    }

    private static func reach(of modifiers: DeclModifierListSyntax, isMember: Bool) -> Reach? {
        for modifier in modifiers {
            switch modifier.name.tokenKind {
            case .keyword(.open), .keyword(.public):
                return .everywhere
            case .keyword(.package), .keyword(.internal):
                return .module
            case .keyword(.fileprivate):
                return .file
            case .keyword(.private):
                return isMember ? .nowhere : .file
            default:
                continue
            }
        }
        return nil
    }
}

private extension Syntax {
    /// The type or extension that the node is a member of.
    var enclosingDeclGroup: Syntax? {
        var node = parent
        while let current = node {
            if current.isProtocol(DeclGroupSyntax.self) {
                return current
            }
            node = current.parent
        }
        return nil
    }
}
