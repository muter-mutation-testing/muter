#if os(macOS)
import Foundation
@testable import muterCore
import SnapshotTesting
import XCTest

/// Snapshots of the `--tui` screen. The dashboard draws with ncurses on a screen that is not shown, and the
/// snapshots hold the text of its rows. They do not hold the colors.
@available(macOS 15, *)
final class TerminalDashboardTests: XCTestCase {
    private let sizes = [(140, 46), (120, 34), (120, 24), (90, 30), (40, 10)]

    private var notificationCenter: NotificationCenter!
    private var dashboard: TerminalDashboard!
    private var currentDate = Date(timeIntervalSince1970: 1_700_000_000)
    private var projectDirectory: URL!
    private var mutatedDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TerminalDashboardTests-\(UUID().uuidString)")
        projectDirectory = root.appendingPathComponent("Calculator")
        mutatedDirectory = root.appendingPathComponent("Calculator_mutated")
        let sources = projectDirectory.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try calculatorSource.write(to: sources.appendingPathComponent("Calculator.swift"), atomically: true, encoding: .utf8)

        notificationCenter = NotificationCenter()
        dashboard = TerminalDashboard(
            notificationCenter: notificationCenter,
            options: .make(mutationOperatorsList: MutationOperator.Id.allCases, skipCoverage: true),
            projectPath: "/Users/muter/Projects/Calculator",
            configuration: MuterConfiguration(
                executable: "/usr/bin/swift",
                arguments: ["test"],
                excludeList: ["Tests"],
                buildSystem: .swift
            ),
            muterVersion: "1.0",
            timeZone: TimeZone(identifier: "UTC")!,
            now: { [unowned self] in currentDate }
        )
        dashboard.observeMutationTesting()
    }

    override func tearDownWithError() throws {
        dashboard = nil
        try? FileManager.default.removeItem(at: projectDirectory.deletingLastPathComponent())
        try super.tearDownWithError()
    }

    // MARK: - Screens

    func test_screen_whileTestingMutants() throws {
        try startTestingMutants()
        assertScreens()
    }

    func test_screen_whenFinished() throws {
        try startTestingMutants()
        finishTesting()
        assertScreens()
    }

    func test_screen_survivorWithDiff() throws {
        try startTestingMutants()
        finishTesting()
        dashboard.press(Int32(UInt8(ascii: "s")))
        dashboard.press(Int32(UInt8(ascii: "j")))
        assertScreens()
    }

    func test_screen_survivorsBeforeAnySurvived() {
        post(.mutationTestingStarted)
        dashboard.press(Int32(UInt8(ascii: "s")))
        assertScreens(sizes: [(120, 34)])
    }

    func test_screen_askingToQuit() throws {
        try startTestingMutants()
        dashboard.press(Int32(UInt8(ascii: "q")))
        assertScreens(sizes: [(120, 34)])
    }

    func test_screen_selectionStaysInTheList() throws {
        try startTestingMutants()
        finishTesting()
        dashboard.press(Int32(UInt8(ascii: "s")))
        for _ in 0 ..< 5 {
            dashboard.press(Int32(UInt8(ascii: "j")))
        }
        dashboard.press(Int32(UInt8(ascii: "k")))
        assertScreens(sizes: [(120, 34)])
    }

    // MARK: - Helpers

    func test_layout() {
        XCTAssertEqual(TerminalDashboard.Layout(rows: 46, columns: 140, logoHeight: 20), .twoColumns(divider: 56, logo: .full))
        XCTAssertEqual(TerminalDashboard.Layout(rows: 34, columns: 120, logoHeight: 20), .twoColumns(divider: 56, logo: .lettersOnly))
        XCTAssertEqual(TerminalDashboard.Layout(rows: 24, columns: 120, logoHeight: 20), .twoColumns(divider: 56, logo: .hidden))
        XCTAssertEqual(TerminalDashboard.Layout(rows: 46, columns: 200, logoHeight: 20), .twoColumns(divider: 80, logo: .full))
        XCTAssertEqual(TerminalDashboard.Layout(rows: 30, columns: 90, logoHeight: 20), .oneColumn)
        XCTAssertEqual(TerminalDashboard.Layout(rows: 19, columns: 140, logoHeight: 20), .oneColumn)
        XCTAssertEqual(TerminalDashboard.Layout(rows: 11, columns: 140, logoHeight: 20), .tooSmall)
        XCTAssertEqual(TerminalDashboard.Layout(rows: 46, columns: 49, logoHeight: 20), .tooSmall)
    }

    func test_wrap() {
        XCTAssertEqual(TerminalDashboard.wrap("short", width: 10), ["short"])
        XCTAssertEqual(TerminalDashboard.wrap("one two three four", width: 9), ["one two", "three", "four"])
        XCTAssertEqual(TerminalDashboard.wrap("abcdefghij", width: 4), ["abcd", "efgh", "ij"])
        XCTAssertEqual(TerminalDashboard.wrap("one two three four", width: 9, indent: 2), ["one two", "  three", "  four"])
        XCTAssertEqual(TerminalDashboard.wrap("✔ killed     a.swift:7  Operator", width: 20), ["✔ killed", "a.swift:7  Operator"])
    }

    func test_shortened() {
        XCTAssertEqual(TerminalDashboard.shortened("/a/b/c", width: 10), "/a/b/c")
        XCTAssertEqual(TerminalDashboard.shortened("/projects/calculator", width: 10), "…alculator")
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(TerminalDashboard.shortened(home + "/Calculator", width: 40), "~/Calculator")
    }

    func test_numbersAndDurations() {
        XCTAssertEqual(TerminalDashboard.number(3), "3")
        XCTAssertEqual(TerminalDashboard.number(1.25), "1.2")
        XCTAssertEqual(TerminalDashboard.duration(59.9), "59s")
        XCTAssertEqual(TerminalDashboard.duration(125), "2m 5s")
    }

    func test_oneCellWide() {
        XCTAssertEqual(TerminalDashboard.oneCellWide("  ✅ Done  "), "Done")
        XCTAssertEqual(TerminalDashboard.oneCellWide("⏱️ timeout", trimming: false), " timeout")
        XCTAssertEqual(TerminalDashboard.oneCellWide("e\u{301}"), "e")
        XCTAssertEqual(TerminalDashboard.oneCellWide("│ ─ ✔ ✘"), "│ ─ ✔ ✘")
    }

    func test_withoutEscapeSequences() {
        XCTAssertEqual(TerminalDashboard.withoutEscapeSequences("\u{1B}[1;32mkilled\u{1B}[0m\r"), "killed")
        XCTAssertEqual(TerminalDashboard.withoutEscapeSequences("\u{1B}[?25lhidden\u{1B}"), "hidden")
    }

    func test_diff_ofAnOperatorChange() {
        let diff = TerminalDashboard.diff(of: operatorChange(outcome: .passed)).map(\.text)

        XCTAssertEqual(diff, [
            "  1 │ struct Calculator {",
            "  2 │     func isPositive(_ value: Int) -> Bool {",
            "- 3 │         value > 0",
            "+ 3 │         value < 0",
            "  4 │     }",
            "  5 │",
            "  6 │     func total(_ values: [Int]) -> Int {",
        ].map { $0.hasSuffix("│") ? $0 + " " : $0 })
    }

    func test_diff_ofARemovedLine() {
        let diff = TerminalDashboard.diff(of: removedCall(outcome: .passed)).map(\.text)

        XCTAssertEqual(diff, [
            "   8 │         for value in values {",
            "   9 │             sum += value",
            "  10 │         }",
            "- 11 │         log(sum)",
            "+ 11 │         ",
            "  12 │         return sum",
            "  13 │     }",
            "  14 │ }",
        ].map { $0.hasSuffix("│") ? $0 + " " : $0 })
    }

    func test_diff_withoutARange_showsTheSnapshot() {
        let mutation = MutationTestOutcome.Mutation.make(
            point: .make(filePath: "/nowhere/Calculator.swift"),
            snapshot: .init(before: "a > b", after: "a < b", description: "changed > to <")
        )

        XCTAssertEqual(TerminalDashboard.diff(of: mutation).map(\.text), ["- a > b", "+ a < b"])
    }

    // MARK: - Scenario

    /// A run of 10 mutants in 2 files. 6 mutants are tested: 3 killed, 2 survived, 1 timed out.
    private func startTestingMutants() throws {
        dashboard.receiveOutput("""
        Muter logo line
        +------------------------------------------------+
        Copying your project to a temporary directory for testing
        Inserting mutant 1 of 10
        Percentage complete: 10%
        \u{1B}[1mFinished copying your project\u{1B}[0m

        """)
        post(.projectCopyStarted)
        post(.projectCopyFinished, object: "/Users/muter/Projects/Calculator_mutated")
        post(.sourceFileDiscoveryStarted)
        post(.sourceFileDiscoveryFinished, object: ["Calculator.swift", "Formatter.swift", "Parser.swift"])
        post(.mutationsDiscoveryStarted)
        post(.mutationsDiscoveryFinished, object: [
            try mapping(file: "Calculator.swift", mutants: 6),
            try mapping(file: "Formatter.swift", mutants: 4),
        ])
        post(.mutationTestingStarted)
        currentDate += 12
        post(.newTestLogAvailable, object: MutationTestLog.make())

        let outcomes: [MutationTestOutcome.Mutation] = [
            plain(.failed, file: "Calculator.swift", line: 7),
            operatorChange(outcome: .passed),
            plain(.failed, file: "Formatter.swift", line: 21),
            plain(.timeout, file: "Formatter.swift", line: 30),
            removedCall(outcome: .passed),
            plain(.runtimeError, file: "Formatter.swift", line: 44),
        ]
        for outcome in outcomes {
            currentDate += 3
            post(.newMutationTestOutcomeAvailable, object: outcome)
        }
    }

    /// The other 4 mutants: 2 killed, 1 build error, 1 killed. Then the run ends.
    private func finishTesting() {
        let outcomes: [MutationTestOutcome.Mutation] = [
            plain(.failed, file: "Formatter.swift", line: 50),
            plain(.buildError, file: "Formatter.swift", line: 51),
            plain(.failed, file: "Calculator.swift", line: 12),
            plain(.failed, file: "Calculator.swift", line: 9),
        ]
        for outcome in outcomes {
            currentDate += 3
            post(.newMutationTestOutcomeAvailable, object: outcome)
        }
        dashboard.receiveOutput("Muter finished running!\nMutation score: 75%\n")
        post(.mutationTestingFinished)
    }

    private func assertScreens(
        sizes: [(Int, Int)]? = nil,
        file: StaticString = #filePath,
        testName: String = #function,
        line: UInt = #line
    ) {
        dashboard.waitForNotifications()
        for (columns, rows) in sizes ?? self.sizes {
            let screen = dashboard.screenText(rows: rows, columns: columns)
            XCTAssertEqual(screen.count, rows, file: file, line: line)
            assertSnapshot(
                of: screen.joined(separator: "\n"),
                as: .lines,
                named: "\(columns)x\(rows)",
                file: file,
                testName: testName,
                line: line
            )
        }
    }

    private func post(_ name: Notification.Name, object: Any? = nil) {
        notificationCenter.post(name: name, object: object)
        // The dashboard handles a notification on its own queue. The clock must not move before it does.
        dashboard.waitForNotifications()
    }

    private func mapping(file: String, mutants: Int) throws -> SchemataMutationMapping {
        try SchemataMutationMapping.make(
            filePath: file,
            ("func f() {}", try (0 ..< mutants).map { try MutationSchema.make(id: $0, filePath: file) })
        )
    }

    private func plain(_ outcome: TestSuiteOutcome, file: String, line: Int) -> MutationTestOutcome.Mutation {
        .make(
            testSuiteOutcome: outcome,
            point: .make(
                mutationOperatorId: .ror,
                filePath: mutatedDirectory.appendingPathComponent("Sources/\(file)").path,
                position: MutationPosition(utf8Offset: 0, line: line, column: 9)
            ),
            snapshot: .init(before: "==", after: "!=", description: "changed == to !="),
            originalProjectDirectoryUrl: projectDirectory,
            mutatedProjectDirectoryURL: mutatedDirectory
        )
    }

    /// `>` becomes `<` on line 3 of `Calculator.swift`.
    private func operatorChange(outcome: TestSuiteOutcome) -> MutationTestOutcome.Mutation {
        .make(
            testSuiteOutcome: outcome,
            point: .make(
                mutationOperatorId: .ror,
                filePath: mutatedDirectory.appendingPathComponent("Sources/Calculator.swift").path,
                position: MutationPosition(utf8Offset: 0, line: 3, column: 15)
            ),
            snapshot: .init(before: ">", after: "<", description: "changed > to <"),
            originalProjectDirectoryUrl: projectDirectory,
            mutatedProjectDirectoryURL: mutatedDirectory,
            range: MutationRange(
                start: MutationPosition(utf8Offset: 0, line: 3, column: 15),
                end: MutationPosition(utf8Offset: 0, line: 3, column: 16)
            ),
            replacement: "<"
        )
    }

    /// The call `log(sum)` on line 11 of `Calculator.swift` is removed.
    private func removedCall(outcome: TestSuiteOutcome) -> MutationTestOutcome.Mutation {
        .make(
            testSuiteOutcome: outcome,
            point: .make(
                mutationOperatorId: .removeSideEffects,
                filePath: mutatedDirectory.appendingPathComponent("Sources/Calculator.swift").path,
                position: MutationPosition(utf8Offset: 0, line: 11, column: 9)
            ),
            snapshot: .init(before: "log(sum)", after: "", description: "removed line"),
            originalProjectDirectoryUrl: projectDirectory,
            mutatedProjectDirectoryURL: mutatedDirectory,
            range: MutationRange(
                start: MutationPosition(utf8Offset: 0, line: 11, column: 9),
                end: MutationPosition(utf8Offset: 0, line: 11, column: 17)
            ),
            replacement: ""
        )
    }
}

private let calculatorSource = """
struct Calculator {
    func isPositive(_ value: Int) -> Bool {
        value > 0
    }

    func total(_ values: [Int]) -> Int {
        var sum = 0
        for value in values {
            sum += value
        }
        log(sum)
        return sum
    }
}

"""
#endif
