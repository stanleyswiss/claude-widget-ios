import Foundation
import ClaudeUsageCore

/// Codex usage can't be read via the API from a third-party webview — the
/// `/wham/usage` endpoint is sentinel/proof-of-work gated (cookie-only is 401 and
/// no Bearer token is obtainable from the web session). So, like CodexBar's web
/// path, we navigate to the rendered Codex usage page and scrape the numbers.
///
/// This build parses only when the page states "used"/"remaining" explicitly; on
/// anything else it returns a diagnostic dump of the usage-relevant lines so the
/// exact on-page wording can drive the final parser.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let usageURL = URL(string: ChatGPTAPI.usagePageURL)!
        await service.loadPage(usageURL)

        let js = """
        const out = { path: location.pathname + location.hash, auth: '?', lines: [] };
        try { const el = document.getElementById('client-bootstrap'); if (el) { const j = JSON.parse(el.textContent); out.auth = j.auth_status || (j.user ? 'logged_in' : 'anon'); } } catch (e) {}
        const ls = (document.body.innerText || '').split('\\n').map(s => s.trim()).filter(Boolean);
        out.lines = ls.filter(l => /%|\\b5\\s*?h\\b|5[- ]hour|weekly|\\b7[\\s-]?d\\b|reset|remaining|limit|credit|code\\s*review/i.test(l)).slice(0, 40);
        return JSON.stringify(out);
        """

        var lines: [String] = []
        var auth = "?"
        var path = "?"
        for i in 0..<16 {
            try? await Task.sleep(nanoseconds: 1_500_000_000) // let the SPA hydrate
            guard let raw = await service.evalJS(js),
                  let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { continue }
            path = obj["path"] as? String ?? path
            auth = obj["auth"] as? String ?? auth
            lines = (obj["lines"] as? [String]) ?? []
            if !path.contains("codex"), i < 8 { await service.loadPage(usageURL); continue } // SPA wandered
            if let snap = parse(lines: lines, now: Date()) { return .success(snap) }
        }

        if auth == "logged_out" || auth == "anon" { return .needsLogin }
        let dump = String(lines.prefix(24).joined(separator: " | ").prefix(360))
        return .transient("cx p=\(path) auth=\(auth) :: \(dump)")
    }

    /// Parse only when a line states used/remaining explicitly (avoids showing wrong numbers).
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
