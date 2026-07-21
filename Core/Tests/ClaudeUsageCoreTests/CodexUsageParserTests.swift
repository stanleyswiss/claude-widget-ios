import XCTest
@testable import ClaudeUsageCore

final class CodexUsageParserTests: XCTestCase {
    func testParsesPrimaryAndSecondaryWindows() throws {
        // primary=5h, secondary=weekly; reset_at is epoch seconds.
        let body = Data("""
        {"rate_limit":{
          "primary_window":{"used_percent":17.5,"reset_at":1782064800},
          "secondary_window":{"used_percent":8,"reset_at":1782583200}},
          "plan_type":"pro"}
        """.utf8)
        let snap = try CodexUsageParser.parse(body, now: Date(timeIntervalSince1970: 1_782_000_000))
        XCTAssertEqual(snap.fiveHour.utilization, 17.5, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.utilization, 8, accuracy: 0.001)
        XCTAssertEqual(snap.fiveHour.resetsAt, Date(timeIntervalSince1970: 1782064800))
        XCTAssertEqual(snap.sevenDay.resetsAt, Date(timeIntervalSince1970: 1782583200))
    }

    // Real-world Plus response (2026): only a weekly window, reported under
    // primary_window, with secondary_window == null. Must not throw (previously
    // surfaced as a bogus "HTTP 200" error) and must land in the 1W slot.
    func testWeeklyOnlyPrimaryWithNullSecondary() throws {
        let body = Data("""
        {"rate_limit":{
          "primary_window":{"used_percent":42,"limit_window_seconds":604800,"reset_at":1785261035},
          "secondary_window":null},
          "plan_type":"plus"}
        """.utf8)
        let snap = try CodexUsageParser.parse(body, now: Date(timeIntervalSince1970: 1_784_353_810))
        XCTAssertEqual(snap.sevenDay.utilization, 42, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.resetsAt, Date(timeIntervalSince1970: 1785261035))
        XCTAssertEqual(snap.fiveHour.utilization, 0, accuracy: 0.001) // absent -> zeroed
    }

    // limit_window_seconds classifies the slot, even if the API swaps positions.
    func testClassifiesWindowsByLength() throws {
        let body = Data("""
        {"rate_limit":{
          "primary_window":{"used_percent":5,"limit_window_seconds":18000,"reset_at":1782064800},
          "secondary_window":{"used_percent":63,"limit_window_seconds":604800,"reset_at":1782583200}}}
        """.utf8)
        let snap = try CodexUsageParser.parse(body, now: Date(timeIntervalSince1970: 1_782_000_000))
        XCTAssertEqual(snap.fiveHour.utilization, 5, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.utilization, 63, accuracy: 0.001)
    }

    func testMissingRateLimitThrows() {
        XCTAssertThrowsError(try CodexUsageParser.parse(Data("{}".utf8), now: Date()))
    }

    func testMalformedThrows() {
        XCTAssertThrowsError(try CodexUsageParser.parse(Data("not json".utf8), now: Date()))
    }
}
