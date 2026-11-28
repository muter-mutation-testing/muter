import Foundation

/// Reads the index store that the coverage build wrote, for the files that Muter can mutate.
/// The index tells Muter the types in the unmutated code, such as the function that an operator
/// calls.
///
/// Nothing fails when the index is missing: Muter then mutates without type information.
struct LoadSymbolIndex: MutationStep {
    private let loadLibrary: () -> IndexStoreLibrary?
    private let demangle: ([String]) -> [String: String]

    init(
        loadLibrary: @escaping () -> IndexStoreLibrary? = Self.toolchainLibrary,
        demangle: @escaping ([String]) -> [String: String] = Self.toolchainDemangle
    ) {
        self.loadLibrary = loadLibrary
        self.demangle = demangle
    }

    func run(
        with state: AnyMutationTestState
    ) async throws -> [MutationTestState.Change] {
        guard let path = state.projectCoverage.indexStorePath else {
            CoverageDiagnostics.debug("index store: the build system has none")
            return []
        }

        guard FileManager.default.fileExists(atPath: path) else {
            CoverageDiagnostics.debug("index store: \(path) does not exist")
            return []
        }

        guard let library = loadLibrary() else {
            CoverageDiagnostics.debug("index store: the Swift toolchain has no libIndexStore")
            return []
        }

        do {
            let store = try IndexStore(path: path, library: library)
            let index = Self.index(
                of: store,
                files: state.sourceFileCandidates,
                projectDirectory: state.mutatedProjectDirectoryURL.path,
                demangle: demangle
            )
            CoverageDiagnostics.debug("index store: \(path), \(index.count) occurrences, \(index.signatureCount) signatures")
            return [.symbolIndexLoaded(index)]
        } catch {
            CoverageDiagnostics.debug("index store: \(error)")
            return []
        }
    }

    /// The index of `files`, with the type facts of all the files under `projectDirectory`: a type
    /// can conform to a protocol in a file that Muter does not mutate.
    static func index(
        of store: IndexStore,
        files: [String],
        projectDirectory: String,
        demangle: ([String]) -> [String: String]
    ) -> SymbolIndex {
        let occurrences = store.occurrences(inFiles: files)
        // The type-aware operators check the signatures of functions: Arithmetic Operator
        // Replacement the type of an operator, Remove Side Effects a `Never` result, also of a
        // function from another module. Properties and types need none. One `swift-demangle`
        // run reads them all.
        let typeFacts = store.occurrences(inFilesUnder: projectDirectory, where: SymbolIndex.isTypeFact)
        let signatures = demangle(SymbolIndex.swiftFunctionUSRs(in: occurrences + typeFacts).sorted())
        return SymbolIndex(occurrences: occurrences, typeFacts: typeFacts, signatures: signatures)
    }

    static func toolchainLibrary() -> IndexStoreLibrary? {
        SwiftToolchain.current().flatMap(IndexStoreLibrary.init(toolchain:))
    }

    static func toolchainDemangle(_ usrs: [String]) -> [String: String] {
        guard !usrs.isEmpty, let toolchain = SwiftToolchain.current() else {
            return [:]
        }

        return SwiftDemangler(toolchain: toolchain).demangle(usrs)
    }
}
