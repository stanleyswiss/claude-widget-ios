import Foundation
import ClaudeUsageCore

/// Codex fetch from a logged-in chatgpt.com session. Tries the same-origin
/// `/backend-api/wham/usage` call with cookies (and, as a backup, a Bearer token
/// if `/api/auth/session` exposes one). On failure returns a compact diagnostic
/// in `.transient(...)` so the failing step is visible in the app UI.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let js = """
        async function run() {
          const out = { s: 0, keys: '', acct: '', wc: 0, wb: 0, body: '' };
          const sess = await fetch('/api/auth/session', { credentials: 'include' });
          out.s = sess.status;
          let sj = {};
          try { sj = await sess.json(); } catch (e) { out.keys = 'NOTJSON'; }
          if (sj && typeof sj === 'object' && !out.keys) out.keys = Object.keys(sj).join(',');
          const token = (sj && sj.accessToken) || '';

          try {
            const ac = await fetch('/backend-api/accounts/check/v4-2023-04-27', { credentials: 'include' });
            if (ac.status === 200) {
              const aj = await ac.json();
              const ord = aj.account_ordering || [];
              if (ord.length) out.acct = ord[0];
              else if (aj.accounts) { const k = Object.keys(aj.accounts)[0]; if (k) out.acct = k; }
            }
          } catch (e) {}

          // 1) cookie-only (same-origin)
          try {
            const h = { 'Accept': 'application/json' };
            if (out.acct) h['ChatGPT-Account-Id'] = out.acct;
            const u1 = await fetch('/backend-api/wham/usage', { credentials: 'include', headers: h });
            out.wc = u1.status;
            if (u1.status === 200) out.body = await u1.text();
          } catch (e) { out.wc = -1; }

          // 2) bearer (only if cookie path failed and we have a token)
          if (!out.body && token) {
            try {
              const h = { 'Accept': 'application/json', 'Authorization': 'Bearer ' + token };
              if (out.acct) h['ChatGPT-Account-Id'] = out.acct;
              const u2 = await fetch('/backend-api/wham/usage', { credentials: 'include', headers: h });
              out.wb = u2.status;
              if (u2.status === 200) out.body = await u2.text();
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
        let s = obj["s"] as? Int ?? 0
        let keys = obj["keys"] as? String ?? "?"
        let acct = obj["acct"] as? String ?? ""
        let wc = obj["wc"] as? Int ?? 0
        let wb = obj["wb"] as? Int ?? 0

        if s != 200 { return .needsLogin }
        if !acct.isEmpty { service.store.accountId = acct }

        if let body = obj["body"] as? String, !body.isEmpty,
           let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
            return .success(snap)
        }
        let acctTag = acct.isEmpty ? "none" : "ok"
        return .transient("cx s=\(s) k=[\(keys.prefix(40))] acct=\(acctTag) wc=\(wc) wb=\(wb)")
    }
}
