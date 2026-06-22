import Foundation
import ClaudeUsageCore

/// Codex fetch from a logged-in chatgpt.com session. The token + rendered numbers
/// live on the Codex usage page, so we navigate there first, hunt a Bearer token
/// (`__NEXT_DATA__`/HTML) for `/wham/usage`, and if that yields nothing, dump a
/// snippet of the page text so the rendered layout is visible for scraping.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        await service.loadPage(URL(string: ChatGPTAPI.usagePageURL)!)
        try? await Task.sleep(nanoseconds: 3_000_000_000) // let the SPA render

        let js = """
        async function run() {
          const out = { path: location.pathname, tokSrc: 'none', tokLen: 0, acct: '', wb: 0, body: '', text: '' };
          function deepFind(o, key, d) {
            if (!o || typeof o !== 'object' || d > 9) return null;
            if (typeof o[key] === 'string' && o[key].length > 20) return o[key];
            for (const k in o) { const r = deepFind(o[k], key, d + 1); if (r) return r; }
            return null;
          }
          let token = '';
          try { const el = document.getElementById('__NEXT_DATA__'); if (el) { const t = deepFind(JSON.parse(el.textContent), 'accessToken', 0); if (t) { token = t; out.tokSrc = 'next'; } } } catch (e) {}
          if (!token) { try { const m = document.documentElement.innerHTML.match(/"accessToken":"([^"]+)"/); if (m) { token = m[1]; out.tokSrc = 'html'; } } catch (e) {} }
          out.tokLen = token.length;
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
          if (!out.body) { out.text = (document.body.innerText || '').replace(/\\s+/g, ' ').trim().slice(0, 280); }
          return out;
        }
        return JSON.stringify(await run());
        """
        guard let raw = await service.evalJS(js),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            return .transient("cx-eval-nil")
        }
        let path = obj["path"] as? String ?? "?"
        let tokSrc = obj["tokSrc"] as? String ?? "none"
        let tokLen = obj["tokLen"] as? Int ?? 0
        let acct = obj["acct"] as? String ?? ""
        let wb = obj["wb"] as? Int ?? 0
        let text = obj["text"] as? String ?? ""
        if !acct.isEmpty { service.store.accountId = acct }

        if let body = obj["body"] as? String, !body.isEmpty,
           let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
            return .success(snap)
        }
        return .transient("cx p=\(path) tok=\(tokSrc)(\(tokLen)) acct=\(acct.isEmpty ? "no" : "ok") wb=\(wb) :: \(text)")
    }
}
