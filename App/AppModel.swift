import Foundation
import SwiftUI
import WidgetKit
import ClaudeUsageCore

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: SharedStore
    let providers: [Provider]
    let services: [Provider: UsageService]

    @Published var snapshots: [Provider: UsageSnapshot] = [:]
    @Published var needsLogin: [Provider: Bool] = [:]
    @Published var accents: [Provider: String] = [:]
    @Published var lastError: [Provider: String] = [:]
    @Published var isRefreshing = false

    init() {
        let defaults = UserDefaults(suiteName: AppConfig.appGroupID)
        let store = SharedStore(defaults: defaults ?? .standard)
        store.migrateLegacyKeysIfNeeded()
        self.store = store

        let configs: [ProviderConfig] = [.claude, .codex]
        self.providers = configs.map(\.provider)
        var svc: [Provider: UsageService] = [:]
        for c in configs { svc[c.provider] = UsageService(config: c, store: store) }
        self.services = svc

        for c in configs {
            snapshots[c.provider] = store.snapshot(for: c.provider)
            needsLogin[c.provider] = store.authState(for: c.provider) == .needsLogin
            accents[c.provider] = store.accentColorHex(for: c.provider) ?? c.defaultAccentHex
            if c.usesWebView { svc[c.provider]?.loadSite() }
        }
        // Codex auth is a stored token, not a web session.
        if services[.codex] != nil { needsLogin[.codex] = CodexTokenStore.load() == nil }
    }

    /// Store a pasted ~/.codex/auth.json and refresh Codex usage.
    func setCodexToken(fromPastedJSON text: String) async -> Bool {
        guard let token = CodexAuth.parseAuthJSON(text) else { return false }
        CodexTokenStore.save(token)
        store.accountId = token.accountId
        needsLogin[.codex] = false
        await refresh(.codex)
        return true
    }

    func service(_ p: Provider) -> UsageService { services[p]! }

    func refresh(_ p: Provider) async {
        guard let service = services[p] else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        switch await service.refresh() {
        case .success(let s):
            snapshots[p] = s; needsLogin[p] = false; lastError[p] = nil
            await harvest(p)
        case .needsLogin:
            needsLogin[p] = true
        case .transient(let why):
            lastError[p] = why
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refreshAll() async { for p in providers { await refresh(p) } }

    func setAccent(_ hex: String, for p: Provider) {
        accents[p] = hex
        store.setAccentColorHex(hex, for: p)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func logout(_ p: Provider) async {
        guard let service = services[p] else { return }
        if service.config.usesWebView {
            await service.clearSession()
            service.loadSite()
        }
        Keychain.deleteCredentials(for: p)
        if p == .codex { CodexTokenStore.delete() }
        snapshots[p] = nil
        needsLogin[p] = true
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Harvest cookies + UA for the background URLSession path.
    private func harvest(_ p: Provider) async {
        guard let service = services[p], service.config.usesWebView else { return }
        let ua = await service.evalJS("return navigator.userAgent;")
        guard let ua, !ua.isEmpty else { return }
        let cookieStore = service.webView.configuration.websiteDataStore.httpCookieStore
        let cookies: [HTTPCookie] = await withCheckedContinuation { cont in
            cookieStore.getAllCookies { cont.resume(returning: $0) }
        }
        let host = service.config.loginURL.host ?? ""
        let bare = host.replacingOccurrences(of: "www.", with: "")
        let mine = cookies.filter { bare.contains($0.domain.replacingOccurrences(of: "www.", with: "")) || $0.domain.contains(bare) }
        guard !mine.isEmpty else { return }
        let header = mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        Keychain.saveCredentials(Credentials(cookieHeader: header, userAgent: ua, accountId: store.accountId), for: p)
    }
}
