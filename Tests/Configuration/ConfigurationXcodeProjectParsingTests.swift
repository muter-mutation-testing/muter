@testable import muterCore
import XCTest

final class ConfigurationXcodeProjectParsingTests: MuterTestCase {

    func test_withDerivedDataPath() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: [
                "-project",
                "iOSApp.xcodeproj",
                "-scheme",
                "iOSApp",
                "-destination",
                "platform=iOS Simulator,name=iPhone SE (3rd generation)",
                "-derivedDataPath",
                "foo/bar",
                "test",
            ]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            [
                "-project",
                "iOSApp.xcodeproj",
                "-scheme",
                "iOSApp",
                "-destination",
                "platform=iOS Simulator,name=iPhone SE (3rd generation)",
                "-derivedDataPath",
                "foo/bar",
                "clean",
                "build-for-testing",
            ]
        )

        XCTAssertEqual(sut.derivedDataPath, "foo/bar")
    }

    func test_withoutDerivedDataPath() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: [
                "-project",
                "iOSApp.xcodeproj",
                "-scheme",
                "iOSApp",
                "-destination",
                "platform=iOS Simulator,name=iPhone SE (3rd generation)",
                "test",
            ]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            [
                "-project",
                "iOSApp.xcodeproj",
                "-scheme",
                "iOSApp",
                "-destination",
                "platform=iOS Simulator,name=iPhone SE (3rd generation)",
                "-derivedDataPath",
                "DerivedData",
                "clean",
                "build-for-testing"
            ]
        )

        XCTAssertEqual(sut.derivedDataPath, "DerivedData")
    }

    func test_schemeNamedTest_withDerivedDataPath_keepsTheScheme() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: ["-scheme", "test", "-derivedDataPath", "foo/bar", "test"]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            ["-scheme", "test", "-derivedDataPath", "foo/bar", "clean", "build-for-testing"]
        )
    }

    func test_schemeNamedTest_withAFlagBeforeTheTestAction_keepsTheScheme() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: ["-scheme", "test", "-quiet", "test"]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            ["-scheme", "test", "-quiet", "-derivedDataPath", "DerivedData", "clean", "build-for-testing"]
        )
    }

    func test_schemeNamedTest_afterTheTestAction_keepsTheScheme() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: ["test", "-scheme", "test"]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            ["-scheme", "test", "-derivedDataPath", "DerivedData", "clean", "build-for-testing"]
        )
    }

    func test_testTargetNamedTest_keepsTheTarget() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: ["-scheme", "App", "-only-testing", "test", "test"]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            [
                "-scheme", "App", "-only-testing", "test",
                "-derivedDataPath", "DerivedData", "clean", "build-for-testing",
            ]
        )
    }

    func test_flagBeforeTheOnlyTestAction_leavesOutTheAction() {
        let sut = MuterConfiguration(
            executable: "/path/to/xcodebuild",
            arguments: ["-scheme", "App", "-quiet", "test"]
        )

        XCTAssertEqual(
            sut.buildForTestingArguments,
            ["-scheme", "App", "-quiet", "-derivedDataPath", "DerivedData", "clean", "build-for-testing"]
        )
    }
}
