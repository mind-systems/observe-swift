import XCTest
@testable import Observe

final class LevelTests: XCTestCase {

    // Every case in Level.allCases must map to the expected (severityNumber, severityText).
    func testSeverityTableCoversAllCases() {
        let expected: [Level: (number: Int, text: String)] = [
            .trace: (1,  "TRACE"),
            .debug: (5,  "DEBUG"),
            .info:  (9,  "INFO"),
            .warn:  (13, "WARN"),
            .error: (17, "ERROR"),
            .fatal: (21, "FATAL"),
        ]

        for level in Level.allCases {
            guard let pair = expected[level] else {
                XCTFail("Level.\(level) has no expected entry — add it to this test and to Level.severity")
                continue
            }
            XCTAssertEqual(level.severityNumber, pair.number,
                           "Level.\(level) severityNumber mismatch")
            XCTAssertEqual(level.severityText, pair.text,
                           "Level.\(level) severityText mismatch")
        }

        // Guard: if a new case is added to Level without updating this test, it fails here.
        XCTAssertEqual(Level.allCases.count, expected.count,
                       "Level.allCases count doesn't match expected table — update this test")
    }

    func testRawValues() {
        XCTAssertEqual(Level.trace.rawValue, "trace")
        XCTAssertEqual(Level.debug.rawValue, "debug")
        XCTAssertEqual(Level.info.rawValue,  "info")
        XCTAssertEqual(Level.warn.rawValue,  "warn")
        XCTAssertEqual(Level.error.rawValue, "error")
        XCTAssertEqual(Level.fatal.rawValue, "fatal")
    }
}
