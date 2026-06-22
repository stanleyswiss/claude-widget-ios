import Foundation
import ClaudeUsageCore

/// Codex fetch from a logged-in chatgpt.com session. `/wham/usage` needs a Bearer
/// access token (cookie-only is 401) and `/api/auth/session` no longer exposes it,
/// so we hunt the token in the page (`__NEXT_DATA__`, then raw HTML) and resolve
/// the account id via `accounts/check`. On failure returns a compact diagnostic.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let js = """
        async function run() {
          const out = { tokSrc: 'none', tokLen: 0, acct: '', wb: 0, body: '' };

          function deepFind(o, key, depth) {
            if (!o || typeof o !== 'object' || depth > 8) return null;
            if (typeof o[key] === 'string' && o[key].length > 20) return o[key];
            for (const k in o) { const r = deepFind(o[k], key, depth + 1); if (r) return r; }
            return null;
          }

          let token = '';
          try {
            const sess = await fetch('/api/auth/session', { credentials: 'include' });
            if (sess.status === 200) { const sj = await sess.json(); token = (sj && sj.accessToken) || ''; if (token) out.tokSrc = 'session'; }
          } catch (e) {}
          if (!token) {
            try {
              const el = document.getElementById('__NEXT_DATA__');
              if (el) { const t = deepFind(JSON.parse(el.textContent), 'accessToken', 0); if (t) { token = t; out.tokSrc = 'next'; } }
            } catch (e) {}
          }
          if (!token) {
            try {
              const m = document.documentElement.innerHTML.match(/"accessToken":"([^"]+)"/);
              if (m) { token = m[1]; out.tokSrc = 'html'; }
            } catch (e) {}
          }
          out.tokLen = token.length;

          try {
            const ac = await fetch('/backend-api/accounts/check/v4-2023-04-27', { credentials: 'include' });
            if (ac.status === 200) {
              const aj = await ac.json();
              const ord = aj.account_ordering || [];
              if (ord.length) out.acct = ord[0];
              else if (aj.accounts) { const k = Object.keys(aj.accounts)[0]; if (k) out.acct = k; }
            }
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
        let tokSrc = obj["tokSrc"] as? String ?? "none"
        let tokLen = obj["tokLen"] as? Int ?? 0
        let acct = obj["acct"] as? String ?? ""
        let wb = obj["wb"] as? Int ?? 0
        if !acct.isEmpty { service.store.accountId = acct }

        if let body = obj["body"] as? String, !body.isEmpty,
           let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
            return .success(snap)
        }
        return .transient("cx tok=\(tokSrc)(\(tokLen)) acct=\(acct.isEmpty ? "none" : "ok") wb=\(wb)")
    }
}
