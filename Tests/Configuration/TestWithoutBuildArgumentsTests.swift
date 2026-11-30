@testable import muterCore
import XCTest

final class TestWithoutBuildArgumentsTests: MuterTestCase {
    private let destination = "platform=iOS Simulator,name=iPhone 17"
    private let todaysArguments = [
        "test-without-building",
        "-destination",
        "platform=iOS Simulator,name=iPhone 17",
        "-xctestrun",
        "muter.xctestrun",
        "-collect-test-diagnostics",
        "never",
    ]

    private func configuration(_ arguments: [String]) -> MuterConfiguration {
        MuterConfiguration(executable: "/usr/bin/xcodebuild", arguments: arguments)
    }

    func test_withoutTestSelectionFlags_passesTodaysArguments() {
        let sut = configuration(["-scheme", "App", "-destination", destination, "test"])

        XCTAssertEqual(sut.testWithoutBuildArguments(with: "muter.xctestrun"), todaysArguments)
    }

    func test_forwardsTheJoinedForm() {
        let sut = configuration([
            "-scheme", "App", "-destination", destination, "-only-testing:AppTests/EditTests", "test",
        ])

        XCTAssertEqual(
            sut.testWithoutBuildArguments(with: "muter.xctestrun"),
            todaysArguments + ["-only-testing:AppTests/EditTests"]
        )
    }

    func test_forwardsTheSeparateFormWithItsValue() {
        let sut = configuration([
            "-scheme", "App", "-destination", destination, "-skip-testing", "AppTests/SlowTests", "test",
        ])

        XCTAssertEqual(
            sut.testWithoutBuildArguments(with: "muter.xctestrun"),
            todaysArguments + ["-skip-testing", "AppTests/SlowTests"]
        )
    }

    func test_forwardsEveryAllowedFlagInItsOriginalOrder() {
        let sut = configuration([
            "-parallel-testing-enabled", "NO",
            "-scheme", "App",
            "-only-testing:AppTests/A",
            "-destination", destination,
            "-only-test-configuration", "Fast",
            "-skip-test-configuration", "Slow",
            "-parallel-testing-worker-count", "2",
            "-maximum-parallel-testing-workers", "4",
            "-skip-testing:AppTests/B",
            "test",
        ])

        XCTAssertEqual(
            sut.testWithoutBuildArguments(with: "muter.xctestrun"),
            todaysArguments + [
                "-parallel-testing-enabled", "NO",
                "-only-testing:AppTests/A",
                "-only-test-configuration", "Fast",
                "-skip-test-configuration", "Slow",
                "-parallel-testing-worker-count", "2",
                "-maximum-parallel-testing-workers", "4",
                "-skip-testing:AppTests/B",
            ]
        )
    }

    func test_doesNotForwardRetryOrRepeatFlags() {
        let sut = configuration([
            "-scheme", "App", "-destination", destination,
            "-retry-tests-on-failure",
            "-test-iterations", "3",
            "-run-tests-until-failure",
            "test",
        ])

        XCTAssertEqual(sut.testWithoutBuildArguments(with: "muter.xctestrun"), todaysArguments)
    }
}
