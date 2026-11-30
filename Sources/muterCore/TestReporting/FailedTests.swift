import Foundation

/// The number of tests that failed in a test run, read from its log.
enum FailedTests {
    /// The failed XCTest tests, plus the failed Swift Testing tests, plus the failed tests of an
    /// `xcodebuild` parallel run, or `nil` when the log has none of their results (for example, the
    /// build failed or the run was stopped).
    static func count(in testLog: String) -> Int? {
        let xcTest = xcTestFailures(in: testLog)
        let swiftTesting = swiftTestingFailures(in: testLog)
        let parallel = parallelFailures(in: testLog)

        guard xcTest != nil || swiftTesting != nil || parallel != nil else {
            return nil
        }

        return (xcTest ?? 0) + (swiftTesting ?? 0) + (parallel ?? 0)
    }

    /// XCTest prints `Executed 12 tests, with 2 failures (0 unexpected) …` for each suite and for the
    /// whole run. The whole run's line has the highest count, also when the runner restarted after
    /// a crash, because it then prints the totals of all launches. Skipped tests come before the
    /// failures: `Executed 12 tests, with 3 tests skipped and 2 failures …`.
    static func xcTestFailures(in testLog: String) -> Int? {
        let pattern = #"Executed \d+ tests?, with (?:\d+ tests? skipped and )?(\d+) failures?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(testLog.startIndex..., in: testLog)
        let counts = regex.matches(in: testLog, range: range).compactMap { match -> Int? in
            Range(match.range(at: 1), in: testLog).flatMap { Int(testLog[$0]) }
        }

        return counts.max()
    }

    /// Swift Testing prints `✘ Test name() failed after …` once for each failed test, and a
    /// `Test run with N tests …` summary at the end.
    static func swiftTestingFailures(in testLog: String) -> Int? {
        let lines = testLog.components(separatedBy: .newlines).map(\.trimmed)
        guard lines.contains(where: { $0.contains("Test run with") }) else {
            return nil
        }

        let failedTests = lines
            .filter { $0.hasPrefix("✘ Test ") && !$0.hasPrefix("✘ Test run") }
            .compactMap { line in line.range(of: " failed after ").map { String(line[..<$0.lowerBound]) } }

        return Set(failedTests).count
    }

    /// With parallel testing, `xcodebuild` prints no summary for either framework. It prints
    /// `Test case 'Suite.test()' failed on 'My Mac - xctest (123)' …` for each test, and repeats the
    /// line for each argument of a parameterized test. A test that crashed has the same line.
    static func parallelFailures(in testLog: String) -> Int? {
        let pattern = #"^Test case '(.+)' (passed|failed|skipped) on '"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else {
            return nil
        }

        let range = NSRange(testLog.startIndex..., in: testLog)
        let matches = regex.matches(in: testLog, range: range)
        guard !matches.isEmpty else {
            return nil
        }

        let failedTests = matches.compactMap { match -> Substring? in
            guard let name = Range(match.range(at: 1), in: testLog),
                  let result = Range(match.range(at: 2), in: testLog),
                  testLog[result] == "failed" else {
                return nil
            }
            return testLog[name]
        }

        return Set(failedTests).count
    }
}
