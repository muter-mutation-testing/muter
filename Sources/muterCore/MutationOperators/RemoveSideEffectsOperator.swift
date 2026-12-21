import Foundation
import SwiftSyntax

enum RemoveSideEffectsOperator {
    final class Visitor: MuterVisitor {
        private var concurrencyPropertiesInFile = [String]()
        private let concurrencyTypes = [
            "DispatchSemaphore",
            "NSRecursiveLock",
            "NSCondition",
            "NSConditionLock",
        ]

        /// The index store names the type of a lock that a method is called on. `NSLock` and
        /// `NSLocking` are among them: without the index, Muter cannot tell such a property from
        /// others.
        private let indexedConcurrencyTypes: Set = [
            "DispatchSemaphore",
            "NSLock",
            "NSLocking",
            "NSRecursiveLock",
            "NSCondition",
            "NSConditionLock",
        ]

        private static let systemUntestedFunctionNames = [
            "print",
            "fatalError",
            "preconditionFailure",
            "exit",
            "abort",
        ]

        private lazy var untestedFunctionNames: [String] = Self.systemUntestedFunctionNames
            + (configuration?.excludeCallList ?? [])

        convenience init(
            configuration: MuterConfiguration? = nil,
            sourceCodeInfo: SourceCodeInfo,
            regionsWithoutCoverage: [Region] = []
        ) {
            self.init(
                configuration: configuration,
                sourceCodeInfo: sourceCodeInfo,
                mutationOperatorId: .removeSideEffects,
                regionsWithoutCoverage: regionsWithoutCoverage
            )
        }

        override func visit(_ node: PatternBindingListSyntax) -> SyntaxVisitorContinueKind {
            for statement in node where statementsContainsConcurrencyTypes(statement) {
                let property = propertyName(from: statement)
                concurrencyPropertiesInFile.append(property)
            }

            return super.visit(node)
        }

        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
            removeSideEffectAt(node.body)

            return super.visit(node)
        }

        override func visit(_ node: GuardStmtSyntax) -> SyntaxVisitorContinueKind {
            removeSideEffectAt(node.body)

            return super.visit(node)
        }

        override func visit(_ node: WhileStmtSyntax) -> SyntaxVisitorContinueKind {
            removeSideEffectAt(node.body)

            return super.visit(node)
        }

        override func visit(_ node: RepeatStmtSyntax) -> SyntaxVisitorContinueKind {
            removeSideEffectAt(node.body)

            return super.visit(node)
        }

        override func visit(_ node: DoStmtSyntax) -> SyntaxVisitorContinueKind {
            removeSideEffectAt(node.body)

            return super.visit(node)
        }

        /// Statements inside a closure, for example the body passed to `forEach`. Two rules keep the
        /// mutants compiling, as for function bodies:
        /// - A closure with one statement can return that statement's value implicitly, so removing it
        ///   would change the closure's type. Only closures with more than one statement are mutated.
        /// - A closure that contains `guard`, `for`, `while`, `repeat` or `do` is skipped, because a
        ///   `guard let` declares names that later statements use. Those statements' own bodies are
        ///   mutated instead.
        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.statements.count > 1,
                  !containsNodesThatWillBeVisited(node.statements)
            else {
                return super.visit(node)
            }

            removeSideEffectAt(node.statements)

            return super.visit(node)
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard let body = node.body,
                  !node.hasImplicitReturn,
                  !containsNodesThatWillBeVisited(body)
            else {
                return super.visit(node)
            }

            removeSideEffectAt(body)

            return super.visit(node)
        }

        private func removeSideEffectAt(_ body: CodeBlockSyntax) {
            removeSideEffectAt(body.statements)
        }

        private func removeSideEffectAt(_ statements: CodeBlockItemListSyntax) {
            for statement in statements where statementContainsMutableToken(statement) {
                let newCodeBlockItemList = statements.removing(statement)

                let position = endLocation(for: statement)
                let snapshot = MutationOperator.Snapshot(
                    before: statement.description.trimmed.inlined,
                    after: "removed line",
                    description: "removed line"
                )

                add(
                    mutation: newCodeBlockItemList,
                    with: statements,
                    at: position,
                    snapshot: snapshot,
                    startLine: startLocation(for: statement).line,
                    mutatedNode: statement,
                    replacement: ""
                )
            }
        }

        private func statementContainsMutableToken(_ statement: CodeBlockItemListSyntax.Element) -> Bool {
            let doesntContainVariableAssignment = doesntContainVariableAssignment(statement.allChildren)
            let containsDiscardedResult = discardsAResult(statement)

            let containsFunctionCall = statement.allChildren
                .include(functionCallStatements)
                .exclude(untestedFunctionCallStatements)
                .count >= 1

            let doesntContainPossibleDeadlock = !statement.allChildren
                .exclude(concurrencyStatements)
                .isEmpty

            return doesntContainVariableAssignment
                && doesntContainPossibleDeadlock
                && (containsDiscardedResult || containsFunctionCall)
        }

        /// `_ = expr` or `let _ = expr`, read from the syntax tree. Searching the statement's text for
        /// `_ = ` also matched string literals and comments, so a declaration such as
        /// `let body = "_ = \(value)"` was removed, and the later uses of `body` did not compile.
        private func discardsAResult(_ statement: CodeBlockItemListSyntax.Element) -> Bool {
            if let sequence = statement.item.as(SequenceExprSyntax.self) {
                let elements = Array(sequence.elements)
                return elements.count >= 3
                    && elements[0].is(DiscardAssignmentExprSyntax.self)
                    && elements[1].is(AssignmentExprSyntax.self)
            }
            if let declaration = statement.item.as(VariableDeclSyntax.self),
               declaration.bindings.count == 1,
               let binding = declaration.bindings.first {
                return binding.pattern.is(WildcardPatternSyntax.self) && binding.initializer != nil
            }
            return false
        }

        private func doesntContainVariableAssignment(_ children: SyntaxChildren) -> Bool {
            let childrenAssignment = children.count(variableAssignmentStatements) == 0
            let doStatementAssignment = filterDoStatement(children).count(variableAssignmentStatements) == 0

            return childrenAssignment || doStatementAssignment
        }

        private func filterDoStatement(_ children: SyntaxChildren) -> [Syntax] {
            children
                .compactMap { $0.as(DoStmtSyntax.self) }
                .map(\.body)
                .compactMap(Syntax.init)
        }

        private func variableAssignmentStatements(_ node: Syntax) -> Bool {
            node.is(VariableDeclSyntax.self)
        }

        private func functionCallStatements(_ node: Syntax) -> Bool {
            node.is(FunctionCallExprSyntax.self)
        }

        private func concurrencyStatements(_ node: Syntax) -> Bool {
            // The index adds the locks that the file does not create, also in a call inside the
            // call, such as `queue.async { semaphore.signal() }`. A lock that the file creates still
            // counts when the index names another type, such as a protocol.
            let lockCalls = node.descendants(FunctionCallExprSyntax.self).compactMap { indexedCall(Syntax($0)) }
            if lockCalls.contains(where: { $0.receiverTypes.contains(where: indexedConcurrencyTypes.contains) }) {
                return true
            }

            guard let functionCallSyntax = node.as(FunctionCallExprSyntax.self),
                  let calledExpression = functionCallSyntax.calledExpression.as(MemberAccessExprSyntax.self),
                  let variableName = calledExpression.base?.description.trimmed
            else {
                return false
            }

            return concurrencyPropertiesInFile.contains(variableName)
        }

        /// Whether the call, or a call inside it, such as `log()` in `consume(log())`, is one that
        /// Muter does not remove.
        private func untestedFunctionCallStatements(_ node: Syntax) -> Bool {
            guard symbolIndex != nil else {
                return untestedFunctionNames.contains { name in node.description.contains(name) }
            }

            let calls = node.descendants(FunctionCallExprSyntax.self).map(Syntax.init)
            return calls.contains { call in
                if let indexed = indexedCall(call) {
                    return isUntested(indexed, node: call)
                }
                return untestedFunctionNames.contains { name in call.description.contains(name) }
            }
        }

        /// With the index, a call is matched by the function it calls, not by its text. The text
        /// of `printer.send(job)` contains `print`, but the call does not call `print`.
        private func isUntested(_ call: IndexedCall, node: Syntax) -> Bool {
            let name = call.symbol.name.prefix { $0 != "(" }
            // A project function that never returns, such as one that wraps `fatalError`. Without
            // it, a `guard` body falls through, which does not compile.
            if symbolIndex?.signature(of: call.symbol)?.hasSuffix("-> Swift.Never") == true {
                return true
            }

            // `print` and the others are free functions, from the system or from a project that
            // replaces one. A method with such a name, such as `document.print()`, is mutated,
            // wherever its type is defined.
            if call.symbol.kind == .function, Self.systemUntestedFunctionNames.contains(String(name)) {
                return true
            }

            // The `excludeCalls` names match the called function. A name with a `.`, such as
            // `Logger.log`, matches the text of the call, as without the index.
            return (configuration?.excludeCallList ?? []).contains { excluded in
                excluded.contains(".") ? node.description.contains(excluded) : excluded == name
            }
        }

        /// The function that a call calls, from the index store, and the types of the value it is
        /// called on. It is `nil` without an index, or when the index has no symbol for the call.
        private func indexedCall(_ node: Syntax) -> IndexedCall? {
            guard symbolIndex != nil,
                  let call = node.as(FunctionCallExprSyntax.self),
                  let name = calledName(call.calledExpression),
                  let occurrence = referencedOccurrence(at: name)
            else {
                return nil
            }

            return IndexedCall(
                symbol: occurrence.symbol,
                receiverTypes: occurrence.relations.filter { $0.roles.contains(.receivedBy) }.map(\.symbol.name)
            )
        }

        /// The name token of the called function: `wait` in `self.semaphore.wait()`.
        private func calledName(_ expression: ExprSyntax) -> TokenSyntax? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                return reference.baseName
            }
            if let member = expression.as(MemberAccessExprSyntax.self) {
                return member.declName.baseName
            }
            if let generic = expression.as(GenericSpecializationExprSyntax.self) {
                return calledName(generic.expression)
            }
            return nil
        }

        // This is to avoid false positives for code block items such as do statement
        // We are going to visit them individually
        private func containsNodesThatWillBeVisited(_ node: CodeBlockSyntax) -> Bool {
            containsNodesThatWillBeVisited(node.statements)
        }

        private func containsNodesThatWillBeVisited(_ statements: CodeBlockItemListSyntax) -> Bool {
            let skippableNodes: [SyntaxProtocol.Type] = [
                ForStmtSyntax.self,
                GuardStmtSyntax.self,
                WhileStmtSyntax.self,
                RepeatStmtSyntax.self,
                DoStmtSyntax.self,
            ]
            let syntaxNodes = statements.map(\.item._syntaxNode)
            for item in syntaxNodes {
                for s in skippableNodes {
                    if item.is(s) {
                        return true
                    }
                }
            }

            return false
        }

        private func statementsContainsConcurrencyTypes(_ statement: PatternBindingSyntax) -> Bool {
            guard let functionCallSyntax = statement.initializer?.value.as(FunctionCallExprSyntax.self) else {
                return false
            }

            let expressionSyntax = functionCallSyntax.calledExpression

            return concurrencyTypes.contains(expressionSyntax.description.trimmed)
        }

        private func propertyName(from patternSyntax: PatternBindingSyntax) -> String {
            patternSyntax.pattern.description.trimmed
        }
    }
}

private struct IndexedCall {
    let symbol: IndexSymbol
    let receiverTypes: [String]
}

private extension CodeBlockItemListSyntax {
    /// The list without `statement`. It is matched by identity, not by text, because an identical
    /// statement elsewhere in the block is a mutant of its own.
    ///
    /// The removed statement takes its leading trivia with it, and that trivia holds the line break
    /// before it. A statement after it on the same line, after a `;`, has no line break of its own,
    /// so it gets the removed statement's leading trivia. Without that, removing `reload();` from
    /// `prepare()` followed by `reload(); notify()` gave `prepare()notify()`, which does not compile.
    func removing(_ statement: Element) -> CodeBlockItemListSyntax {
        var remaining = [Element]()
        var removedTrivia: Trivia?
        for item in self {
            if item.id == statement.id {
                removedTrivia = item.leadingTrivia
                continue
            }
            var kept = item
            if let trivia = removedTrivia, !item.leadingTrivia.contains(where: \.isNewline) {
                kept.leadingTrivia = trivia + item.leadingTrivia
            }
            removedTrivia = nil
            remaining.append(kept)
        }
        return CodeBlockItemListSyntax(remaining)
    }
}
