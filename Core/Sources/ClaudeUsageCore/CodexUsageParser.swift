import Foundation

/// Parses GET /backend-api/wham/usage (Codex rate limits) into a UsageSnapshot.
///
/// The API reports up to two windows under `rate_limit` — `primary_window` and
/// `secondary_window` — but the shape varies by plan. Some accounts get a short
/// (~5h) window plus a weekly one; others (e.g. current Plus) get only a single
/// weekly window under `primary_window` with `secondary_window` set to `null`.
///
/// So we classify each *present* window by its `limit_window_seconds` and route it
/// to the 5h or 1W slot, rather than assuming primary=5h / secondary=weekly. A
/// `null`/absent window is treated as zero usage instead of throwing — throwing
/// previously bubbled up as a bogus "HTTP 200" error in the app even though the
/// request succeeded.
public enum CodexUsageParser {
    public static func parse(_ body: Data, now: Date) throws -> UsageSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let rl = root["rate_limit"] as? [String: Any] else {
            throw UsageParseError.invalidJSON
        }

        let empty = UsageWindow(utilization: 0, resetsAt: Date(timeIntervalSince1970: 0))
        var fiveHour = empty
        var sevenDay = empty

        // primary defaults to the short window and secondary to the weekly one,
        // but an explicit limit_window_seconds always wins (>= 1 day => weekly).
        if let p = read(rl["primary_window"]) {
            if p.isWeekly(default: false) { sevenDay = p.window } else { fiveHour = p.window }
        }
        if let s = read(rl["secondary_window"]) {
            if s.isWeekly(default: true) { sevenDay = s.window } else { fiveHour = s.window }
        }

        return UsageSnapshot(fiveHour: fiveHour, sevenDay: sevenDay, fetchedAt: now)
    }

    private struct RawWindow {
        let window: UsageWindow
        let seconds: Double?
        /// A window is "weekly" if it spans >= 1 day; when limit_window_seconds is
        /// absent, fall back to the caller's positional guess.
        func isWeekly(default fallback: Bool) -> Bool {
            if let seconds { return seconds >= 86_400 }
            return fallback
        }
    }

    /// nil when the key is absent or JSON `null` (NSNull won't cast to a dictionary).
    private static func read(_ any: Any?) -> RawWindow? {
        guard let obj = any as? [String: Any] else { return nil }
        let util = (obj["used_percent"] as? NSNumber)?.doubleValue ?? 0
        let reset = (obj["reset_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            ?? Date(timeIntervalSince1970: 0)
        let seconds = (obj["limit_window_seconds"] as? NSNumber)?.doubleValue
        return RawWindow(window: UsageWindow(utilization: util, resetsAt: reset), seconds: seconds)
    }
}
