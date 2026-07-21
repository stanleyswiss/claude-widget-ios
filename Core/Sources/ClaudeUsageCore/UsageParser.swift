import Foundation

public enum UsageParseError: Error, Equatable {
    case invalidJSON
    case missingWindow(String)
}

public enum UsageParser {
    /// Parses the body of GET /api/organizations/{org}/usage.
    public static func parse(_ body: Data, now: Date) throws -> UsageSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw UsageParseError.invalidJSON
        }
        return UsageSnapshot(
            fiveHour: try window(in: root, key: "five_hour"),
            sevenDay: try window(in: root, key: "seven_day"),
            scoped: scopedWeekly(in: root),
            fetchedAt: now)
    }

    /// The most-constraining model-scoped limit (e.g. "Fable") from the new
    /// `limits` array, or nil if the account has none. Anthropic moved per-model
    /// limits out of the flat `seven_day_*` fields into `limits[]`, each carrying a
    /// `scope.model.display_name`.
    private static func scopedWeekly(in root: [String: Any]) -> ScopedWindow? {
        guard let limits = root["limits"] as? [[String: Any]] else { return nil }
        let scoped: [ScopedWindow] = limits.compactMap { entry in
            guard let scope = entry["scope"] as? [String: Any],
                  let model = scope["model"] as? [String: Any],
                  let name = model["display_name"] as? String, !name.isEmpty else { return nil }
            let pct = (entry["percent"] as? NSNumber)?.doubleValue ?? 0
            let reset = ISO8601.parse(entry["resets_at"] as? String ?? "") ?? Date(timeIntervalSince1970: 0)
            return ScopedWindow(label: name, utilization: pct, resetsAt: reset)
        }
        return scoped.max { $0.utilization < $1.utilization }
    }

    private static func window(in root: [String: Any], key: String) throws -> UsageWindow {
        guard let obj = root[key] as? [String: Any] else {
            throw UsageParseError.missingWindow(key)
        }
        let util = (obj["utilization"] as? NSNumber)?.doubleValue ?? 0
        let reset = ISO8601.parse(obj["resets_at"] as? String ?? "") ?? Date(timeIntervalSince1970: 0)
        return UsageWindow(utilization: util, resetsAt: reset)
    }
}
