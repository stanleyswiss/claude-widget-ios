import Foundation
import ClaudeUsageCore

/// Codex usage can't be read via the API from a third-party webview (the
/// `/wham/usage` endpoint is sentinel/proof-of-work gated). The only route is to
/// scrape the rendered Codex usage page — but the right URL/route is uncertain
/// and some deep links redirect to home. This build probes several candidate
/// Codex URLs and reports which one stays on a Codex page with content.
struct CodexFetchStrategy: ProviderFetchStrategy {
    private let candidates = [
        "/codex/settings/usage",
        "/codex/cloud/settings/usage",
        "/codex/cloud/settings/analytics",
        "/codex/settings/analytics",
    ]

    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let scanJS = """
        const out = { path: location.pathname, n: 0, lines: [] };
        const ls = (document.body.innerText || '').split('\\n').map(s => s.trim()).filter(Boolean);
        out.lines = ls.filter(l => /%|\\b5\\s*?h\\b|5[- ]hour|weekly|\\b7[\\s-]?d\\b|reset|remaining|limit|credit|code\\s*review/i.test(l)).slice(0, 40);
        out.n = out.lines.length;
        return JSON.stringify(out);
        """

        var report: [String] = []
        for path in candidates {
            await service.loadPage(URL(string: ChatGPTAPI.base + path)!)
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let raw = await service.evalJS(scanJS),
                  let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
                report.append("\(path)->?"); continue
            }
            let landed = obj["path"] as? String ?? "?"
            let n = obj["n"] as? Int ?? 0
            let lines = (obj["lines"] as? [String]) ?? []
            report.append("\(landed)(\(n))")

            // A real Codex settings sub-page (not the marketing splash at /codex).
            if landed.contains("/codex/"), landed.contains("setting") || landed.contains("analytic") || landed.contains("usage") {
                if let snap = parse(lines: lines, now: Date()) { return .success(snap) }
                if n >= 1 {
                    let dump = String(lines.prefix(20).joined(separator: " | ").prefix(320))
                    return .transient("cx OK \(landed) :: \(dump)")
                }
            }
        }
        return .transient("cx none " + String(report.joined(separator: " ; ").prefix(340)))
    }

    /// Parse only when a line states used/remaining explicitly (avoids wrong numbers).
    private func parse(lines: [String], now: Date) -> UsageSnapshot? {
        guard let five = used(in: lines, isWindow: { isFiveHour($0) }),
              let week = used(in: lines, isWindow: { isWeekly($0) }) else { return nil }
        return UsageSnapshot(
            fiveHour: UsageWindow(utilization: five, resetsAt: now.addingTimeInterval(5 * 3600)),
            sevenDay: UsageWindow(utilization: week, resetsAt: now.addingTimeInterval(7 * 86400)),
            fetchedAt: now)
    }

    private func used(in lines: [String], isWindow: (String) -> Bool) -> Double? {
        guard let idx = lines.firstIndex(where: isWindow) else { return nil }
        for j in idx..<min(idx + 6, lines.count) {
            guard let pct = firstPercent(lines[j]) else { continue }
            let l = lines[j].lowercased()
            if l.contains("remaining") || l.contains("left") { return max(0, 100 - pct) }
            if l.contains("used") || l.contains("spent") || l.contains("consumed") { return pct }
        }
        return nil
    }

    private func isFiveHour(_ s: String) -> Bool {
        let x = s.lowercased()
        return x.range(of: #"\b5\s*h\b"#, options: .regularExpression) != nil || x.contains("5-hour") || x.contains("5 hour")
    }
    private func isWeekly(_ s: String) -> Bool {
        let x = s.lowercased()
        return x.contains("weekly") || x.contains("7-day") || x.contains("7 day")
            || x.range(of: #"\b7\s*d\b"#, options: .regularExpression) != nil
    }
    private func firstPercent(_ s: String) -> Double? {
        guard let r = s.range(of: #"\d{1,3}\s*%"#, options: .regularExpression) else { return nil }
        return Double(s[r].filter { $0.isNumber })
    }
}
