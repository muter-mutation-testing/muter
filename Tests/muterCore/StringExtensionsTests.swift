@testable import muterCore
import XCTest

final class StringExtensionsTests: XCTestCase {
    func testUTF8OffsetToCharOffset() {
        let string = "バルーンの表示判定"

        // Test valid offset
        XCTAssertEqual(string.convertToCharOffset(from: 3), 1)

        // Test invalid offset (negative)
        XCTAssertNil(string.convertToCharOffset(from: -1))

        // Test invalid offset (beyond string length)
        XCTAssertNil(string.convertToCharOffset(from: string.utf8.count + 1))

        XCTAssertNil(string.convertToCharOffset(from: 2))
    }

    // NSRegularExpression counts UTF-16 units. A range of the string's Characters is shorter whenever one of them
    // takes more than one unit, as an emoji, a decomposed accent or a CRLF line ending does, and cut off the search.
    func test_regexHelpersSearchTheWholeString_afterCharactersOfSeveralUTF16Units() {
        let text = "👍 Cafe\u{301}\r\nTest.xcresult"

        XCTAssertEqual(text.firstMatchOf("^.*.xcresult$", options: .anchorsMatchLines), "Test.xcresult")
        XCTAssertTrue(text.matches("xcresult$"))
        XCTAssertEqual(text.stringsMatchingRegex("\\w+$"), ["xcresult"])
    }
}
