import Foundation
import ClaudeUsageCore

/// Codex fetch from a logged-in chatgpt.com session. Confirms the session is
/// actually signed in (not an anonymous session), resolves the account id, mints
/// the Bearer token from `/api/auth/session`, then GETs `/backend-api/wham/usage`.
/// On failure returns a compact diagnostic in `.transient(...)`.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let js = """
        async function run() {
          const out = { loggedIn: false, keys: '', tokLen: 0, acct: '', wb: 0, body: '' };
          let sj = {};
          try { const sess = await fetch('/api/auth/session', { credentials: 'include' }); if (sess.status === 200) sj = await sess.json(); } catch (e) {}
          if (sj && typeof sj === 'object') out.keys = Object.keys(sj).join(',');
          out.loggedIn = !!(sj && (sj.user || sj.accessToken));
          const token = (sj && sj.accessToken) || '';
          out.tokLen = token.length;
          if (!out.loggedIn) return out;

          try {
            const ac = await fetch('/backend-api/accounts/check/v4-2023-04-27', { credentials: 'include' });
            if (ac.status === 200) { const aj = await ac.json(); const ord = aj.account_ordering || []; if (ord.length) out.acct = ord[0]; else if (aj.accounts) { const k = Object.keys(aj.accounts)[0]; if (k) out.acct = k; } }
          } catch (e) {}

          if (token) {
            try {
              const h = { 'Accept': 'application/json', 'Authorization': 'Bearer ' + token };
              if (out.acct) h['ChatGPT-Account-Id'] = out.acct;
              const u = await fetch('/backend-api/wham/usage', { credentials: 'include', headers: h });
              out.wb = u.status;
              if (u.status === 200) out.body = await u.text();
            } catch (e) { out.wb = -1; }
          }
          return out;
        }
        return JSON.stringify(await run());
        """
        guard let raw = await service.evalJS(js),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            return .transient("cx-eval-nil")
        }
        let loggedIn = obj["loggedIn"] as? Bool ?? false
        if !loggedIn { return .needsLogin }

        let keys = obj["keys"] as? String ?? "?"
        let tokLen = obj["tokLen"] as? Int ?? 0
        let acct = obj["acct"] as? String ?? ""
        let wb = obj["wb"] as? Int ?? 0
        if !acct.isEmpty { service.store.accountId = acct }

        if let body = obj["body"] as? String, !body.isEmpty,
           let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
            return .success(snap)
        }
        return .transient("cx in tok=\(tokLen) acct=\(acct.isEmpty ? "no" : "ok") wb=\(wb) k=[\(keys.prefix(40))]")
    }
}
