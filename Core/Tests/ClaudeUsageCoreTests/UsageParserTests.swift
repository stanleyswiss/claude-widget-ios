import XCTest
@testable import ClaudeUsageCore

final class UsageParserTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_781_000_000)

    func testParsesBothWindows() throws {
        let json = """
        {"five_hour":{"utilization":62.5,"resets_at":"2026-06-21T18:00:00Z"},
         "seven_day":{"utilization":38,"resets_at":"2026-06-25T09:00:00Z"}}
        """.data(using: .utf8)!
        let snap = try UsageParser.parse(json, now: now)
        XCTAssertEqual(snap.fiveHour.utilization, 62.5, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.utilization, 38, accuracy: 0.001)
        XCTAssertEqual(snap.fiveHour.resetsAt.timeIntervalSince1970, 1782064800, accuracy: 1)
        XCTAssertEqual(snap.fetchedAt, now)
    }

    func testMissingUtilizationDefaultsToZero() throws {
        let json = """
        {"five_hour":{"resets_at":"2026-06-21T18:00:00Z"},
         "seven_day":{"utilization":10,"resets_at":"2026-06-25T09:00:00Z"}}
        """.data(using: .utf8)!
        let snap = try UsageParser.parse(json, now: now)
        XCTAssertEqual(snap.fiveHour.utilization, 0)
    }

    // Real 2026 max-plan shape: flat five_hour/seven_day plus a `limits` array
    // carrying per-model weekly limits. The scoped ("Fable") limit is surfaced.
    func testParsesModelScopedLimitFromLimitsArray() throws {
        let json = """
        {"five_hour":{"utilization":5,"resets_at":"2026-07-21T22:40:00.391838+00:00"},
         "seven_day":{"utilization":20,"resets_at":"2026-07-23T20:00:00.391881+00:00"},
         "limits":[
           {"kind":"session","percent":5,"scope":null,"resets_at":"2026-07-21T22:40:00.391838+00:00"},
           {"kind":"weekly_all","percent":20,"scope":null,"resets_at":"2026-07-23T20:00:00.391881+00:00"},
           {"kind":"weekly_scoped","percent":30,"resets_at":"2026-07-23T20:00:00.392159+00:00",
            "scope":{"model":{"display_name":"Fable","id":null},"surface":null}}]}
        """.data(using: .utf8)!
        let snap = try UsageParser.parse(json, now: now)
        XCTAssertEqual(snap.fiveHour.utilization, 5, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.utilization, 20, accuracy: 0.001)
        XCTAssertEqual(snap.scoped?.label, "Fable")
        XCTAssertEqual(snap.scoped?.utilization ?? -1, 30, accuracy: 0.001)
        XCTAssertEqual(snap.scoped?.resetsAt.timeIntervalSince1970 ?? 0, 1784836800, accuracy: 1)
    }

    // No `limits` array (older accounts / Codex-style) -> scoped is nil, no throw.
    func testNoLimitsArrayLeavesScopedNil() throws {
        let json = """
        {"five_hour":{"utilization":1,"resets_at":"2026-06-21T18:00:00Z"},
         "seven_day":{"utilization":2,"resets_at":"2026-06-25T09:00:00Z"}}
        """.data(using: .utf8)!
        let snap = try UsageParser.parse(json, now: now)
        XCTAssertNil(snap.scoped)
    }

    func testMissingWindowThrows() {
        let json = #"{"five_hour":{"utilization":1,"resets_at":"2026-06-21T18:00:00Z"}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try UsageParser.parse(json, now: now))
    }

    func testInvalidJSONThrows() {
        XCTAssertThrowsError(try UsageParser.parse(Data("nope".utf8), now: now))
    }
}
