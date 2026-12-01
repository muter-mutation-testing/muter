@testable import muterCore
import TestingExtensions
import XCTest

final class TestSuiteResultParsingTests: MuterTestCase {
    func test_logWithoutAnyError() {
        var contents = loadLogFile(named: "testRunWithoutFailures_withTestSucceededFooter.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .passed)

        contents = loadLogFile(named: "testRunWithoutFailures_withTestSucceededFooter_buckOutput.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .passed)
    }

    func test_logWithoutFailure() {
        var contents = loadLogFile(named: "testRunWithFailures_withoutTestFailedFooter.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)

        contents = loadLogFile(named: "testRunWithFailures_swift.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)

        contents = loadLogFile(named: "testRunWithFailures_withTestFailedFooter.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)

        contents = loadLogFile(named: "testRunWithFailures_withTestFailedFooter_singleTestFailure.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)

        contents = loadLogFile(named: "testRunWithFailures_withTestFailedFooter_noTestFailureCount.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)

        contents = loadLogFile(named: "testRunWithFailures_withTestFailedFooter_buckOutput.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)
    }

    func test_logWithFatalErrorAndErrorCodeZero() {
        let contents = loadLogFile(named: "runtimeError_fatalError.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .passed)
    }

    func test_logWithFatalErrorAndErrorCodeNotZero() {
        let contents = loadLogFile(named: "runtimeError_fatalError.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: -127), .runtimeError)
    }

    func test_logWithBuildError() {
        var contents = loadLogFile(named: "buildError_missingProjectFile.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .buildError)

        contents = loadLogFile(named: "buildError_runScriptStepFailed.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .buildError)

        contents = loadLogFile(named: "buildError_invalidSwiftCode.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .buildError)

        contents = loadLogFile(named: "buildError_withTestFailedFooter.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .buildError)

        contents = loadLogFile(named: "buildError_buckOutput.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .buildError)
    }

    private func loadLogFile(named name: String) -> String {
        guard let data = FileManager.default
            .contents(atPath: "\(fixturesDirectory)/TestLogsForParsing/\(name)"),
            let string = String(data: data, encoding: .utf8)
        else {
            fatalError("Unable to load a log file named \(name) for testing the XCTest result parser")
        }

        return string
    }

    // MARK: - Swift Testing

    func test_logWithSwiftTestingFailure() {
        var contents = loadLogFile(named: "testRunWithFailures_swiftTesting.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 1), .failed)

        contents = loadLogFile(named: "testRunWithFailures_swiftTesting_multipleIssues.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 1), .failed)
    }

    func test_logWithSwiftTestingSuccess() {
        let contents = loadLogFile(named: "testRunWithoutFailures_swiftTesting.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .passed)
    }

    func test_logWithSwiftTestingFailureAndExitCodeZero() {
        // Special case: log says "failed" even if exit code is 0
        let contents = loadLogFile(named: "testRunWithFailures_swiftTesting.log")
        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 0), .failed)
    }

    func test_timedOutRunWithoutFailureOrCrash_isATimeout() {
        let log = "Test Suite 'All tests' started at 2026-11-25 11:48:27.092."

        XCTAssertEqual(
            TestSuiteOutcome.from(testLog: log, terminationStatus: 15, timeoutExecution: .timeout),
            .timeout
        )
    }

    func test_timedOutRunThatAlreadyCrashed_isARuntimeError() {
        let log = """
        Test Case '-[FFCParserCombinatorTests.FFCParserCombinatorTests testBacktrack]' passed (0.002 seconds).
        FFCParserCombinator/FFCParserCombinator.swift:105: Fatal error: Unexpectedly found nil while unwrapping an Optional value
        Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.
        """

        XCTAssertEqual(
            TestSuiteOutcome.from(testLog: log, terminationStatus: 15, timeoutExecution: .timeout),
            .runtimeError
        )
    }

    func test_timedOutSwiftTestRunThatAlreadyCrashed_isARuntimeError() {
        let log = "error: Exited with unexpected signal code 11"

        XCTAssertEqual(
            TestSuiteOutcome.from(testLog: log, terminationStatus: 15, timeoutExecution: .timeout),
            .runtimeError
        )
    }

    func test_timedOutRunThatAlreadyFailedATest_isAFailure() {
        let contents = loadLogFile(named: "testRunWithFailures_withoutTestFailedFooter.log")

        XCTAssertEqual(
            TestSuiteOutcome.from(testLog: contents, terminationStatus: 15, timeoutExecution: .timeout),
            .failed
        )
    }

    // XCTest names its skipped tests before its failures, so a run that skipped some and failed reads as failed, not
    // as a runtime error from its exit status alone.
    func test_anXCTestRunWithSkippedTestsAndAFailure_isFailed() {
        let summaries = [
            "Executed 85 tests, with 3 tests skipped and 1 failure (0 unexpected) in 0.104 (0.107) seconds",
            "Executed 85 tests, with 3 tests skipped and 32 failures (0 unexpected) in 0.104 (0.107) seconds",
            "Executed 5 tests, with 1 test skipped and 2 failures (2 unexpected) in 0.010 (0.011) seconds",
        ]
        for summary in summaries {
            let log = """
                Test Suite 'BonMotTests.xctest' failed at 2026-11-20 14:23:20.054.
                \t \(summary)
                """
            XCTAssertEqual(TestSuiteOutcome.from(testLog: log, terminationStatus: 1), .failed, summary)
        }
        // Linux's XCTest says it the same way.
        let linuxLog = """
            Test Case 'LTests.testSkipped' skipped (0.0 seconds)
            Test Suite 'Debug-linux-aarch64.xctest' failed at 2026-11-20 22:40:01.112
            \t Executed 3 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.0 (0.0) seconds
            """
        XCTAssertEqual(TestSuiteOutcome.from(testLog: linuxLog, terminationStatus: 1), .failed)
    }

    func test_anXCTestRunWithSkippedTestsAndNoFailure_passes() {
        let log = """
            Test Suite 'BonMotTests.xctest' passed at 2026-11-20 14:23:20.054.
            \t Executed 85 tests, with 3 tests skipped and 0 failures (0 unexpected) in 0.104 (0.107) seconds
            """
        XCTAssertEqual(TestSuiteOutcome.from(testLog: log, terminationStatus: 0), .passed)
        // A crash after it is still a runtime error: nothing in the log counts a failure.
        XCTAssertEqual(TestSuiteOutcome.from(testLog: log, terminationStatus: 1), .runtimeError)
    }

    // MARK: - Parallel testing

    func test_parallelRunWithFailures_isFailed() {
        let contents = loadLogFile(named: "testRunWithFailures_parallel.log")

        XCTAssertEqual(TestSuiteOutcome.from(testLog: contents, terminationStatus: 65), .failed)
    }

    func test_timedOutParallelRunThatAlreadyFailedATest_isAFailure() {
        let log = "Test case 'SelectedTests.testIsPositive()' failed on 'My Mac - xctest (45943)' (0.286 seconds)"

        XCTAssertEqual(
            TestSuiteOutcome.from(testLog: log, terminationStatus: 15, timeoutExecution: .timeout),
            .failed
        )
    }

    func test_parallelRunWithoutFailures_passes() {
        let log = "Test case 'SelectedTests.testIsPositive()' passed on 'My Mac - xctest (46230)' (0.001 seconds)"

        XCTAssertEqual(TestSuiteOutcome.from(testLog: log, terminationStatus: 0), .passed)
    }

    func test_logWithOnlyTheCommandLine_showsNoStartedTests() {
        let log = """
        Command line invocation:
            /usr/bin/xcodebuild test-without-building -xctestrun muter.xctestrun

        """

        XCTAssertFalse(TestSuiteOutcome.testsStarted(in: log))
    }

    func test_logsOfStartedTests_showStartedTests() {
        XCTAssertTrue(TestSuiteOutcome.testsStarted(in: "Test Suite 'All tests' started at 2026-12-01 13:52:12.143."))
        XCTAssertTrue(TestSuiteOutcome.testsStarted(in: "Test case 'SelectedTests.testIsPositive()' started"))
        XCTAssertTrue(TestSuiteOutcome.testsStarted(in: "􀟈 Test run started."))
    }
}
