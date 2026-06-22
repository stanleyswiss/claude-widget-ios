import Foundation
import ClaudeUsageCore

/// Codex fetch: mint a Bearer token from the chatgpt.com session, resolve the
/// account id (JWT claim, then accounts/check), then GET /backend-api/wham/usage.
/// On failure returns a granular diagnostic in `.transient(...)` so we can see
/// exactly which step broke from the app UI.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let js = """
        async function run() {
          const out = { sessionStatus: 0, hasToken: false, acct: '', acctSrc: 'none', whamStatus: 0, bodyLen: 0, body: '' };
          const s = await fetch('/api/auth/session', { credentials: 'include' });
          out.sessionStatus = s.status;
          if (s.status !== 200) return out;
          const sj = await s.json();
          const token = sj.accessToken || '';
          out.hasToken = !!token;
          if (!token) return out;
          try {
            const part = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
            const p = JSON.parse(atob(part));
            const a = p['https://api.openai.com/auth'] || {};
            if (a.chatgpt_account_id) { out.acct = a.chatgpt_account_id; out.acctSrc = 'jwt'; }
          } catch (e) {}
          if (!out.acct) {
            try {
              const ac = await fetch('/backend-api/accounts/check/v4-2023-04-27', {
                credentials: 'include', headers: { 'Authorization': 'Bearer ' + token } });
              if (ac.status === 200) {
                const aj = await ac.json();
                const ord = aj.account_ordering || [];
                if (ord.length) { out.acct = ord[0]; out.acctSrc = 'check'; }
                else if (aj.accounts) {
                  const k = Object.keys(aj.accounts)[0];
                  if (k) { out.acct = (aj.accounts[k].account && aj.accounts[k].account.account_id) || k; out.acctSrc = 'check2'; }
                }
              }
            } catch (e) {}
          }
          const u = await fetch('/backend-api/wham/usage', {
            credentials: 'include',
            headers: { 'Authorization': 'Bearer ' + token, 'ChatGPT-Account-Id': out.acct, 'Accept': 'application/json' } });
          out.whamStatus = u.status;
          const body = await u.text();
          out.bodyLen = body.length;
          if (u.status === 200) out.body = body;
          return out;
        }
        return JSON.stringify(await run());
        """
        guard let raw = await service.evalJS(js),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            return .transient("cx-eval-nil")
        }
        let sStatus = obj["sessionStatus"] as? Int ?? 0
        let hasToken = obj["hasToken"] as? Bool ?? false
        let acct = obj["acct"] as? String ?? ""
        let acctSrc = obj["acctSrc"] as? String ?? "none"
        let whamStatus = obj["whamStatus"] as? Int ?? 0

        if sStatus != 200 { return .needsLogin }
        if !hasToken { return .transient("cx-notoken") }
        if !acct.isEmpty { service.store.accountId = acct }

        if whamStatus == 200, let body = obj["body"] as? String,
           let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
            return .success(snap)
        }
        if whamStatus == 200 {
            let len = obj["bodyLen"] as? Int ?? 0
            return .transient("cx-parse(len \(len))")
        }
        return .transient("cx wham=\(whamStatus) acct=\(acct.isEmpty ? "EMPTY" : acctSrc)")
    }
}
