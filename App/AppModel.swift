import Foundation
import SwiftUI
import WidgetKit
import ClaudeUsageCore

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let store: SharedStore
    let specs: [ProviderSpec] = ProviderSpec.all
    var providers: [Provider] { specs.map(\.provider) }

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

        for spec in specs {
            let p = spec.provider
            snapshots[p] = store.snapshot(for: p)
            accents[p] = store.accentColorHex(for: p) ?? spec.defaultAccentHex
            needsLogin[p] = TokenStore.load(for: p) == nil
        }
    }

    private func spec(_ p: Provider) -> ProviderSpec { ProviderSpec.spec(for: p) }

    /// Don't re-hit the endpoint if the last successful fetch is younger than this
    /// (auto-refreshes only; "Refresh now" bypasses it). Keeps app opens + widget
    /// taps + background from stacking requests onto a rate-limited endpoint.
    static let minAutoInterval: TimeInterval = 10 * 60
    /// Fallback cool-down after a 429 with no Retry-After header.
    static let defaultBackoff: TimeInterval = 30 * 60

    func refresh(_ p: Provider, force: Bool = false) async {
        let now = Date()

        // Respect a server 429 cool-down (even manual refresh can't override it).
        if let until = store.backoffUntil(for: p), now < until {
            lastError[p] = "Rate-limited — retrying in \(UsageFormat.countdown(to: until, from: now))"
            return
        }
        // Serve cached data if it's still fresh (auto-refresh only).
        if !force, let snap = snapshots[p], now.timeIntervalSince(snap.fetchedAt) < Self.minAutoInterval {
            return
        }

        isRefreshing = true
        defer { isRefreshing = false }
        switch await OAuthUsageClient.fetch(spec(p)) {
        case .success(let s):
            snapshots[p] = s; needsLogin[p] = false; lastError[p] = nil
            store.saveSnapshot(s, for: p); store.setAuthState(.ok, for: p)
            store.setBackoffUntil(nil, for: p)
        case .needsLogin:
            needsLogin[p] = true; store.setAuthState(.needsLogin, for: p)
        case .rateLimited(let retryAfter):
            let until = now.addingTimeInterval(retryAfter ?? Self.defaultBackoff)
            store.setBackoffUntil(until, for: p)
            lastError[p] = "Rate-limited — showing last update"
        case .transient(let why):
            lastError[p] = why
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refreshAll(force: Bool = false) async { for p in providers { await refresh(p, force: force) } }

    /// Store a pasted credential for a provider and refresh its usage.
    func setToken(_ p: Provider, fromPasted text: String) async -> Bool {
        guard let token = spec(p).parseToken(text) else { return false }
        TokenStore.save(token, for: p)
        needsLogin[p] = false
        await refresh(p)
        return true
    }

    func setAccent(_ hex: String, for p: Provider) {
        accents[p] = hex
        store.setAccentColorHex(hex, for: p)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func logout(_ p: Provider) {
        TokenStore.delete(for: p)
        snapshots[p] = nil
        needsLogin[p] = true
        store.setAuthState(.needsLogin, for: p)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
