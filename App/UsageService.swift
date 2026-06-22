import Foundation
import WebKit
import ClaudeUsageCore

/// Owns a persistent WKWebView signed into one provider and fetches usage by
/// running JS inside the page (cookies + Cloudflare handled by the browser).
@MainActor
final class UsageService: NSObject, WKNavigationDelegate {
    struct JSResult { let status: Int; let toLogin: Bool; let body: String }

    let config: ProviderConfig
    let webView: WKWebView
    let store: SharedStore
    var provider: Provider { config.provider }

    private var loadContinuations: [CheckedContinuation<Void, Never>] = []
    private var isLoaded = false

    init(config: ProviderConfig, store: SharedStore) {
        self.config = config
        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = .default()
        self.webView = WKWebView(frame: .zero, configuration: webConfig)
        self.store = store
        super.init()
        self.webView.navigationDelegate = self
    }

    func loadSite() {
        isLoaded = false
        webView.load(URLRequest(url: config.loginURL))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { isLoaded = true; resumeWaiters() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { resumeWaiters() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { resumeWaiters() }

    private func resumeWaiters() {
        let conts = loadContinuations; loadContinuations.removeAll(); conts.forEach { $0.resume() }
    }
    func waitForLoad() async {
        if isLoaded { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in loadContinuations.append(c) }
    }

    /// Loads a specific URL and waits for it (used by provider strategies, e.g. Codex scrape).
    func loadPage(_ url: URL) async {
        isLoaded = false
        webView.load(URLRequest(url: url))
        await waitForLoad()
    }

    /// Runs the provider strategy; persists snapshot + auth on success.
    func refresh() async -> UsageFetchOutcome {
        await waitForLoad()
        let outcome = await config.strategy.fetch(self)
        switch outcome {
        case .success(let snap):
            store.saveSnapshot(snap, for: provider); store.setAuthState(.ok, for: provider)
        case .needsLogin:
            store.setAuthState(.needsLogin, for: provider)
        case .transient:
            break
        }
        return outcome
    }

    /// fetch(path) inside the page; returns status/redirect/body.
    func jsFetch(path: String) async -> JSResult? {
        let js = """
        const res = await fetch(path, { credentials: 'include', headers: { 'Accept': '*/*' } });
        const body = await res.text();
        const toLogin = res.redirected && res.url.indexOf('/login') !== -1;
        return JSON.stringify({ status: res.status, toLogin: toLogin, body: body });
        """
        do {
            let value = try await webView.callAsyncJavaScript(js, arguments: ["path": path], in: nil, contentWorld: .page)
            guard let s = value as? String,
                  let obj = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any],
                  let status = obj["status"] as? Int else { return nil }
            return JSResult(status: status, toLogin: obj["toLogin"] as? Bool ?? false, body: obj["body"] as? String ?? "")
        } catch { return nil }
    }

    /// Evaluate arbitrary JS returning a string (used by Codex for session/account-id).
    func evalJS(_ js: String) async -> String? {
        (try? await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)) as? String
    }

    func clearSession() async {
        let dataStore = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: types)
        let host = config.loginURL.host ?? ""
        let bare = host.replacingOccurrences(of: "www.", with: "")
        let mine = records.filter { $0.displayName.contains(bare) || host.contains($0.displayName) }
        await dataStore.removeData(ofTypes: types, for: mine)
        store.setAuthState(.needsLogin, for: provider)
    }
}
