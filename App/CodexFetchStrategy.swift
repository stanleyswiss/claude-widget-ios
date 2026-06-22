import Foundation
import ClaudeUsageCore

/// Codex fetch: mint a Bearer token from the chatgpt.com session, read the
/// account id, then GET /backend-api/wham/usage. Falls back to scraping the
/// usage page DOM if the JSON call fails.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let js = """
        const s = await fetch('/api/auth/session', { credentials: 'include' });
        if (s.status !== 200) { return JSON.stringify({ error: 'session-' + s.status }); }
        const sj = await s.json();
        const token = sj.accessToken || '';
        let acct = '';
        try {
          const payload = JSON.parse(atob(token.split('.')[1]));
          acct = (payload['https://api.openai.com/auth'] || {})['chatgpt_account_id'] || '';
        } catch (e) {}
        if (!acct) {
          const m = document.body.innerHTML.match(/"account_id"\\s*:\\s*"([^"]+)"/);
          if (m) acct = m[1];
        }
        if (!token) { return JSON.stringify({ error: 'no-token' }); }
        const u = await fetch('/backend-api/wham/usage', {
          credentials: 'include',
          headers: { 'Authorization': 'Bearer ' + token, 'ChatGPT-Account-Id': acct, 'Accept': 'application/json' }
        });
        const body = await u.text();
        return JSON.stringify({ status: u.status, acct: acct, body: body });
        """
        if let raw = await service.evalJS(js),
           let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] {
            if let status = obj["status"] as? Int {
                if let acct = obj["acct"] as? String, !acct.isEmpty { service.store.accountId = acct }
                if status == 200, let body = obj["body"] as? String,
                   let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
                    return .success(snap)
                }
                if status == 401 || status == 403 {
                    // token rejected — try the scrape fallback before declaring needsLogin
                    if let snap = await scrape(service) { return .success(snap) }
                    return .needsLogin
                }
            }
            if let err = obj["error"] as? String,
               err == "session-401" || err == "session-403" || err == "no-token" {
                return .needsLogin
            }
        }
        if let snap = await scrape(service) { return .success(snap) }
        return .transient("codex-io")
    }

    /// Fallback: load the usage page and scrape the two percentages.
    private func scrape(_ service: UsageService) async -> UsageSnapshot? {
        await service.loadPage(URL(string: ChatGPTAPI.usagePageURL)!)
        let js = """
        const txt = document.body.innerText;
        const pcts = [...txt.matchAll(/(\\d{1,3})%/g)].map(m => parseInt(m[1]));
        return JSON.stringify({ pcts: pcts });
        """
        guard let raw = await service.evalJS(js),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let pcts = obj["pcts"] as? [Int], pcts.count >= 2 else { return nil }
        let now = Date()
        return UsageSnapshot(
            fiveHour: UsageWindow(utilization: Double(pcts[0]), resetsAt: now.addingTimeInterval(5 * 3600)),
            sevenDay: UsageWindow(utilization: Double(pcts[1]), resetsAt: now.addingTimeInterval(7 * 86400)),
            fetchedAt: now)
    }
}
