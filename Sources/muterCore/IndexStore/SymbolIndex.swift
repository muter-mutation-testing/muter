import Foundation

/// The occurrences of an index store, ready to look up by source position. Muter uses it to learn
/// the types around a mutation point: which function an operator calls, what a function returns,
/// and which protocols a type conforms to.
struct SymbolIndex: Equatable {
    private struct Position: Hashable {
        let filePath: String
        let line: Int
        let column: Int
    }

    private let occurrencesByPosition: [Position: [IndexOccurrence]]
    /// The protocols that each type conforms to in the indexed code, by USR. A conformance in an
    /// extension counts for the extended type.
    private let protocolsByType: [String: Set<String>]
    /// The type that each extension extends, by the USR of the extension.
    private let extendedTypes: [String: IndexSymbol]
    /// The types that each type conforms to or inherits from directly, by USR.
    private let supertypesByType: [String: Set<IndexSymbol>]
    /// The types that the type facts define. Every supertype that such a type names is known.
    private let knownTypes: Set<String>
    /// The requirements that a comparison operator implements, such as `Comparable.<`, by USR.
    private let requirementsByOperator: [String: Set<String>]
    /// The USRs that the indexed code defines. A system symbol, such as `Int.max`, is not among them.
    private let definedUSRs: Set<String>
    /// The definitions that the compiler wrote for code in the source, by USR.
    private let definitionsByUSR: [String: IndexOccurrence]
    /// The symbols that the indexed code defines, by name, such as `>=(_:_:)`.
    private let definedSymbolsByName: [String: Set<IndexSymbol>]
    /// The module of each indexed file, from the signatures of the functions that it defines.
    private let modulesByFile: [String: String]
    /// The signatures with types of some symbols, by USR, such as
    /// `static Swift.Int.+ infix(Swift.Int, Swift.Int) -> Swift.Int`.
    private let signaturesByUSR: [String: String]

    /// The number of occurrences in the index.
    let count: Int
    /// The number of signatures in the index.
    var signatureCount: Int { signaturesByUSR.count }

    /// - Parameter typeFacts: The `isTypeFact` occurrences of the whole project. They tell which
    ///   operators a type has, also from files that `occurrences` leaves out.
    init(
        occurrences: [IndexOccurrence],
        typeFacts: [IndexOccurrence] = [],
        signatures: [String: String] = [:]
    ) {
        count = occurrences.count
        signaturesByUSR = signatures
        let definitions = occurrences.filter { $0.roles.contains(.definition) }
        definedUSRs = Set(definitions.map(\.symbol.usr))
        definitionsByUSR = Dictionary(
            (definitions + typeFacts)
                .filter { $0.roles.contains(.definition) && !$0.roles.contains(.implicit) }
                .map { ($0.symbol.usr, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        definedSymbolsByName = Dictionary(
            grouping: (definitions + typeFacts.filter { $0.roles.contains(.definition) }).map(\.symbol),
            by: \.name
        ).mapValues(Set.init)
        knownTypes = Set(typeFacts.filter { $0.roles.contains(.definition) && $0.symbol.kind.isType }.map(\.symbol.usr))
        // The first function with a signature in each file gives the module.
        var modulesByPath: [String: String] = [:]
        for definition in definitions where !definition.roles.contains(.implicit) {
            if modulesByPath[definition.filePath] == nil, let signature = signatures[definition.symbol.usr] {
                modulesByPath[definition.filePath] = Self.module(of: signature)
            }
        }
        modulesByFile = Dictionary(
            modulesByPath.map { (Self.normalized($0.key), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        // Few files, many occurrences: each path resolves once.
        var normalizedPaths: [String: String] = [:]
        occurrencesByPosition = Dictionary(grouping: occurrences) { occurrence in
            let path = normalizedPaths[occurrence.filePath] ?? {
                let normalized = Self.normalized(occurrence.filePath)
                normalizedPaths[occurrence.filePath] = normalized
                return normalized
            }()
            return Position(filePath: path, line: occurrence.line, column: occurrence.column)
        }

        // `extension Point: Comparable` records Comparable as a base of the extension, and Point
        // as extended by the extension.
        let conformances = occurrences + typeFacts
        var extendedTypes: [String: IndexSymbol] = [:]
        for occurrence in conformances where occurrence.symbol.kind.isType {
            for relation in occurrence.relations where relation.roles.contains(.extendedBy) {
                extendedTypes[relation.symbol.usr] = occurrence.symbol
            }
        }

        self.extendedTypes = extendedTypes

        var supertypes: [String: Set<IndexSymbol>] = [:]
        for occurrence in conformances where occurrence.symbol.kind.isType {
            for relation in occurrence.relations where relation.roles.contains(.baseOf) {
                let type = extendedTypes[relation.symbol.usr]?.usr ?? relation.symbol.usr
                supertypes[type, default: []].insert(occurrence.symbol)
            }
        }
        supertypesByType = supertypes
        protocolsByType = supertypes.mapValues { Set($0.filter { $0.kind == .protocol }.map(\.usr)) }

        var requirements: [String: Set<String>] = [:]
        for occurrence in conformances where Self.comparisonNames.contains(occurrence.symbol.name) {
            for relation in occurrence.relations where relation.roles.contains(.overrideOf) {
                requirements[occurrence.symbol.usr, default: []].insert(relation.symbol.usr)
            }
        }
        requirementsByOperator = requirements
    }

    /// The occurrences whose name starts at this line and UTF-8 column, both from 1.
    func occurrences(inFile filePath: String, line: Int, column: Int) -> [IndexOccurrence] {
        occurrencesByPosition[Position(filePath: Self.normalized(filePath), line: line, column: column)] ?? []
    }

    /// The symbol that the code at this position uses, such as the function that an operator or a
    /// call resolves to. Implicit occurrences, which the compiler adds for code that is not written,
    /// such as a synthesized initializer at a type's name, are left out.
    func referencedSymbol(inFile filePath: String, line: Int, column: Int) -> IndexSymbol? {
        referencedOccurrence(inFile: filePath, line: line, column: column)?.symbol
    }

    /// The occurrence of the symbol that the code at this position uses, with its relations, such
    /// as the type of the value that a method is called on.
    func referencedOccurrence(inFile filePath: String, line: Int, column: Int) -> IndexOccurrence? {
        occurrences(inFile: filePath, line: line, column: column)
            .first { $0.roles.contains(.reference) && !$0.roles.contains(.implicit) }
    }

    /// The symbol that the code at this position defines, such as a function whose name starts here.
    func definedSymbol(inFile filePath: String, line: Int, column: Int) -> IndexSymbol? {
        occurrences(inFile: filePath, line: line, column: column)
            .first { $0.roles.contains(.definition) && !$0.roles.contains(.implicit) }?
            .symbol
    }

    /// Whether the indexed code defines the symbol, as opposed to a module that it imports.
    func defines(_ symbol: IndexSymbol) -> Bool {
        definedUSRs.contains(symbol.usr)
    }

    /// The symbols with this name that the indexed code defines, such as `>=(_:_:)`.
    func definedSymbols(named name: String) -> Set<IndexSymbol> {
        definedSymbolsByName[name] ?? []
    }

    /// Where the indexed code defines the symbol.
    func definition(of symbol: IndexSymbol) -> IndexOccurrence? {
        definitionsByUSR[symbol.usr]
    }

    /// The type that the symbol is a member of, such as `Point` for `Point.<`, when the indexed
    /// code defines the symbol. A free function has none.
    func parentType(of symbol: IndexSymbol) -> IndexSymbol? {
        definitionsByUSR[symbol.usr]?.relations
            .first { $0.roles.contains(.childOf) }
            .flatMap { extendedTypes[$0.symbol.usr] ?? ($0.symbol.kind.isType ? $0.symbol : nil) }
    }

    private static let comparisonNames = Set(["==", "!=", "<", "<=", ">", ">="].map { "\($0)(_:_:)" })

    /// Whether the occurrence tells which comparison operators a type has: a type, an extension or
    /// a conformance, or a comparison operator and the requirement that it implements.
    static func isTypeFact(_ occurrence: IndexOccurrence) -> Bool {
        if occurrence.symbol.kind.isType {
            return occurrence.roles.contains(.definition)
                || occurrence.relations.contains { !$0.roles.isDisjoint(with: [.baseOf, .extendedBy]) }
        }
        return comparisonNames.contains(occurrence.symbol.name)
            && (occurrence.roles.contains(.definition) || occurrence.relations.contains { $0.roles.contains(.overrideOf) })
    }

    /// Whether the type facts define the type, so that the index has all its supertypes.
    func knows(_ type: IndexSymbol) -> Bool {
        knownTypes.contains(type.usr)
    }

    /// The types that the type conforms to or inherits from, directly or through another type.
    func supertypes(of type: IndexSymbol) -> Set<IndexSymbol> {
        var found: Set<IndexSymbol> = []
        var pending = [type]
        while let next = pending.popLast() {
            for supertype in supertypesByType[next.usr] ?? [] where found.insert(supertype).inserted {
                pending.append(supertype)
            }
        }
        return found
    }

    /// Whether the operator implements a requirement of the protocol, such as `Comparable.<`.
    func implementsRequirement(_ symbol: IndexSymbol, ofProtocolUSR protocolUSR: String) -> Bool {
        requirementsByOperator[symbol.usr]?.contains { $0.hasPrefix(protocolUSR) } == true
    }

    /// The module of the file, when the file defines a function that has a signature.
    func moduleName(ofFile filePath: String) -> String? {
        modulesByFile[Self.normalized(filePath)]
    }

    /// Whether two paths name the same file, after symbolic links resolve.
    func isSameFile(_ first: String, _ second: String) -> Bool {
        Self.normalized(first) == Self.normalized(second)
    }

    /// The module that declares the symbol: `Swift` for `static Swift.Int.< infix(...)` and for
    /// `static (extension in Swift):Swift.Comparable<...>.>= infix(A, A)`, and `Pkg` for
    /// `static (extension in Pkg):Swift.Int.< infix(...)`.
    static func module(of signature: String) -> String {
        var rest = Substring(signature)
        if rest.hasPrefix("static ") {
            rest = rest.dropFirst("static ".count)
        }
        let extensionPrefix = "(extension in "
        if rest.hasPrefix(extensionPrefix), let close = rest.firstIndex(of: ")") {
            return String(rest[rest.index(rest.startIndex, offsetBy: extensionPrefix.count) ..< close])
        }
        return String(rest.prefix { $0 != "." })
    }

    /// The signature with types of the symbol, when Muter demangled it while it loaded the index.
    func signature(of symbol: IndexSymbol) -> String? {
        signaturesByUSR[symbol.usr]
    }

    /// The USRs of the symbols that the indexed code references with one of these names, such as
    /// `+(_:_:)`.
    static func referencedUSRs(in occurrences: [IndexOccurrence], named names: Set<String>) -> [String] {
        Array(Set(occurrences.filter { $0.roles.contains(.reference) && names.contains($0.symbol.name) }.map(\.symbol.usr)))
    }

    /// The USRs of the Swift functions, methods and operators that the indexed code defines or
    /// calls, also the ones from other modules and other files.
    static func swiftFunctionUSRs(in occurrences: [IndexOccurrence]) -> [String] {
        Array(Set(occurrences.filter { $0.symbol.kind.isFunction && $0.symbol.usr.hasPrefix("s:") }.map(\.symbol.usr)))
    }

    /// Whether the indexed code makes the type conform to the protocol. Conformances of system
    /// types, such as `Int: Comparable`, are not in a project's index.
    func conforms(typeUSR: String, toProtocolUSR protocolUSR: String) -> Bool {
        protocolsByType[typeUSR]?.contains(protocolUSR) == true
    }

    /// Paths compare after symbolic links resolve: the compiler records the path it was given.
    private static func normalized(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }
}
