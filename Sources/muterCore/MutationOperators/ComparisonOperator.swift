import Foundation
import SwiftParser
import SwiftSyntax

/// What the index store tells about the type of a comparison, such as `<` for `Int`: whether the
/// type also has another comparison operator. A mutant with an operator that the type does not
/// have does not compile, and all mutants build together.
enum ComparisonOperator {
    static let ordering: Set = ["<", "<=", ">", ">="]
    static let equality: Set = ["==", "!="]

    /// The modules whose comparable types have all the comparison operators. On Linux, `Date` and
    /// `Decimal` come from `FoundationEssentials`.
    private static let systemModules: Set = [
        "Swift", "Foundation", "FoundationEssentials", "CoreFoundation", "CoreGraphics",
    ]

    private static let comparable = "s:SL"
    private static let equatable = "s:SQ"
    private static let hashable = "s:SH"

    /// The protocols of the system that give no comparison operators.
    private static let otherProtocols: Set = [
        "s:Se", "s:SE", "s:s8SendableP", "s:s5ErrorP", "s:s12IdentifiableP",
        "s:s23CustomStringConvertibleP", "s:s28CustomDebugStringConvertibleP",
    ]

    /// Whether the type of the comparison `symbol`, in the file `filePath`, also has `replacement`:
    /// - `true` when the operator comes from a module of the system, or when the project type
    ///   conforms to the protocol that gives `replacement`, or defines a `replacement` that the
    ///   comparison can use.
    /// - `false` when the index proves that the project type has no `replacement`: all its
    ///   supertypes are known, and no operator of the project can apply.
    /// - `nil` when the index cannot tell, such as for an operator of a package.
    static func typeHas(
        _ replacement: String,
        symbol: IndexSymbol,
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
        guard let tail = operandsAndResult(of: signature) else {
            return nil
        }
        let candidates = index.definedSymbols(named: "\(replacement)(_:_:)")
        let twins = candidates.filter { index.signature(of: $0).flatMap(operandsAndResult(of:)) == tail }
        let visibilities = twins.map { twin in
            index.definition(of: twin).flatMap {
                isVisible(
                    $0,
                    signature: index.signature(of: twin) ?? "",
                    fromFile: filePath,
                    besideOperatorIn: SymbolIndex.module(of: signature),
                    index: index
                )
            }
        }
        if visibilities.contains(true) {
            return true
        }

        // An operator that implements a requirement of the protocol belongs to a type that
        // conforms to it. A generic type can conform only for some arguments.
        let protocols = ordering.contains(replacement) ? [comparable] : [equatable, hashable, comparable]
        if !tail.contains("<"), !tail.hasPrefix("(A,"), tail.hasSuffix(") -> Swift.Bool"),
           protocols.contains(where: { index.implementsRequirement(symbol, ofProtocolUSR: $0) }) {
            return true
        }

        guard !visibilities.contains(nil),
              let operands = plainOperands(of: tail),
              let type = index.parentType(of: symbol) ?? operandType(operands[0], index: index),
              index.knows(type)
        else {
            return nil
        }

        // A protocol gives the other operators only for two operands of the type: `Comparable`
        // gives no `<=` for `Point < Int`.
        let supertypes = index.supertypes(of: type)
        if operands[0] == operands[1], name(of: operands[0]) == type.name,
           supertypes.contains(where: { protocols.contains($0.usr) }) {
            return true
        }

        // From here, the answer is "no" only with proof. An enum can be `Equatable` without a
        // written conformance, and an unknown supertype can give any operator.
        let harmless = otherProtocols.union([equatable, hashable, comparable])
        if type.kind == .enum, equality.contains(replacement) {
            return nil
        }
        guard supertypes.allSatisfy({ index.knows($0) || harmless.contains($0.usr) }) else {
            return nil
        }

        // An operator that takes the type or a supertype can apply. So can a free generic operator,
        // and a generic member of the type or of a supertype.
        let names = Set(supertypes.map(\.name) + operands.map(name(of:)))
        let canApply = candidates.subtracting(twins).contains { candidate in
            guard let candidateTail = index.signature(of: candidate).flatMap(operandsAndResult(of:)),
                  let candidateOperands = plainOperands(of: candidateTail)
            else {
                return index.parentType(of: candidate).map { names.contains($0.name) } ?? true
            }
            return candidateOperands.contains { names.contains(name(of: $0)) }
        }
        return canApply ? nil : false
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

    /// The two operands of `(Fixture.Point, Swift.Int) -> Swift.Bool`. Generic operands, optionals
    /// and types with a `private` name give none.
    private static func plainOperands(of tail: Substring) -> [String]? {
        guard tail.hasPrefix("("), tail.hasSuffix(") -> Swift.Bool") else {
            return nil
        }

        let operands = tail.dropFirst().dropLast(") -> Swift.Bool".count).components(separatedBy: ", ")
        let arePlain = operands.allSatisfy { operand in
            operand.contains(".") && operand.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
        }
        return operands.count == 2 && arePlain ? operands : nil
    }

    /// `Point` for `Fixture.Point`.
    private static func name(of type: String) -> String {
        String(type.split(separator: ".").last ?? "")
    }

    /// The type of the first operand of a free operator function, such as `Same` for
    /// `Fixture.< infix(Fixture.Same, Fixture.Same) -> Swift.Bool`, when the project defines exactly
    /// one type with that name, in the module that the operand names.
    private static func operandType(_ operand: String, index: SymbolIndex) -> IndexSymbol? {
        let types = index.definedSymbols(named: name(of: operand)).filter(\.kind.isType)
        let module = operand.prefix { $0 != "." }
        guard types.count == 1, let type = types.first, type.usr.hasPrefix("s:\(module.count)\(module)") else {
            return nil
        }
        return type
    }

    // MARK: - Access

    /// Where code can use a declaration: the narrowest access level of the declaration and of the
    /// types and extensions around it.
    enum Reach: Int, Comparable {
        /// A `private` member operator. Swift finds no such operator, also not inside its type.
        case nowhere
        /// A member of a `private` nested type: the types around it can use it, in the same file.
        case privateType
        case file
        case module
        case package
        case everywhere

        static func < (lhs: Reach, rhs: Reach) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Whether the comparison in `filePath` can use the declaration. The index has no access
    /// levels, so Muter reads the declaration. A public declaration counts in the module of the
    /// original operator, which the comparison already uses, or in the module of the comparison:
    /// the file may not import another module. `nil` when Muter cannot tell.
    private static func isVisible(
        _ definition: IndexOccurrence,
        signature: String,
        fromFile filePath: String,
        besideOperatorIn operatorModule: String,
        index: SymbolIndex
    ) -> Bool? {
        let module = SymbolIndex.module(of: signature)
        let fileModule = index.moduleName(ofFile: filePath)
        switch reach(of: definition) {
        case .everywhere:
            return module == operatorModule || module == fileModule ? true : nil
        case .module:
            return fileModule.map { $0 == module }
        case .package:
            return fileModule == module ? true : nil
        case .file:
            return index.isSameFile(definition.filePath, filePath)
        case .nowhere:
            return false
        case .privateType:
            return index.isSameFile(definition.filePath, filePath) ? nil : false
        case nil:
            return nil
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
                if reach == nil, ownReach == .privateType {
                    return .nowhere
                }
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
            case .keyword(.package):
                return .package
            case .keyword(.internal):
                return .module
            case .keyword(.fileprivate):
                return .file
            case .keyword(.private):
                return isMember ? .privateType : .file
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
