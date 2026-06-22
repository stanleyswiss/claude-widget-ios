# Multi-Provider Widget (Codex + Claude) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Codex (ChatGPT-plan coding allowance) as a second usage provider alongside Claude, with per-widget selection of Claude / Codex / Both.

**Architecture:** Two phases. Phase 1 generalizes storage, services, auth-state, and accent to be **provider-keyed** with Claude as the only provider (no behavior change). Phase 2 adds the Codex provider (same cookie/webview fetch pattern, pointed at chatgpt.com), per-widget `AppIntentConfiguration`, "both" layouts, and Codex background refresh.

**Tech Stack:** Swift 5, SwiftUI, WidgetKit, AppIntents, BackgroundTasks, WebKit (foreground), Keychain, XcodeGen, XCTest.

## Global Constraints

- **Stays LOCAL until on-device validation** — local commits only, NO `git push`, NO PR, until the user confirms it works on device.
- Work on branch `feature/codex-multi-provider` (already created).
- Deployment target **bumps to iOS 17.0** (app + widget) for `AppIntentConfiguration`.
- Build/test REQUIRE the env prefix `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- App Group `group.com.stanleyswiss.claudeusage`. Bundle ids `com.stanleyswiss.claudeusage` / `.widget`.
- Core stays Foundation-only (no SwiftUI/UIKit) so its tests run on the macOS host.
- Never log cookies/tokens. Credentials live in Keychain only.
- Codex endpoint: `GET https://chatgpt.com/backend-api/wham/usage`; token minted via `GET https://chatgpt.com/api/auth/session`; header `ChatGPT-Account-Id` from the token JWT claim `https://api.openai.com/auth.chatgpt_account_id` (fallback `__NEXT_DATA__`); scrape fallback page `https://chatgpt.com/codex/settings/usage`.
- Codex default accent `#30D158` (teal/green); Claude default accent `#FF9500` (orange).
- Commit after each task: `[type] subject` + `Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>`.

Core test command: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core`
App build check: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`

---

# PHASE 1 — Provider refactor (Claude-only, no behavior change)

### Task 1.1: `Provider` enum (Core)

**Files:**
- Create: `Core/Sources/ClaudeUsageCore/Provider.swift`
- Test: `Core/Tests/ClaudeUsageCoreTests/ProviderTests.swift`

**Interfaces:**
- Produces: `enum Provider: String, CaseIterable, Codable, Sendable { case claude; case codex }`.

- [ ] **Step 1: Write the failing test** — `ProviderTests.swift`:

```swift
import XCTest
@testable import ClaudeUsageCore

final class ProviderTests: XCTestCase {
    func testRawValuesAndCases() {
        XCTAssertEqual(Provider.claude.rawValue, "claude")
        XCTAssertEqual(Provider.codex.rawValue, "codex")
        XCTAssertEqual(Provider.allCases, [.claude, .codex])
    }
}
```

- [ ] **Step 2: Run, verify fail**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter ProviderTests`
Expected: FAIL — `cannot find 'Provider' in scope`.

- [ ] **Step 3: Implement** — `Provider.swift`:

```swift
import Foundation

public enum Provider: String, CaseIterable, Codable, Sendable {
    case claude
    case codex
}
```

- [ ] **Step 4: Run, verify pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter ProviderTests`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Core/Sources/ClaudeUsageCore/Provider.swift Core/Tests/ClaudeUsageCoreTests/ProviderTests.swift
git commit -m "[feat] Core: Provider enum (claude, codex)

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 1.2: Provider-keyed `SharedStore` + legacy migration (Core)

**Files:**
- Modify: `Core/Sources/ClaudeUsageCore/SharedStore.swift`
- Test: `Core/Tests/ClaudeUsageCoreTests/SharedStoreTests.swift`

**Interfaces:**
- Consumes: `Provider`, `UsageSnapshot`, `AuthState`.
- Produces on `SharedStore`:
  - `func snapshot(for: Provider) -> UsageSnapshot?`
  - `func saveSnapshot(_: UsageSnapshot, for: Provider)`
  - `func authState(for: Provider) -> AuthState`
  - `func setAuthState(_: AuthState, for: Provider)`
  - `func accentColorHex(for: Provider) -> String?`
  - `func setAccentColorHex(_: String?, for: Provider)`
  - `var accountId: String?` (Codex; `usage.accountId`)
  - `func migrateLegacyKeysIfNeeded()`
  - Keeps `var orgId: String?`.

- [ ] **Step 1: Write the failing tests** — replace the body of `SharedStoreTests.swift` with:

```swift
import XCTest
@testable import ClaudeUsageCore

final class SharedStoreTests: XCTestCase {
    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: "test." + UUID().uuidString)!
    }

    private func sampleSnap(_ u: Double) -> UsageSnapshot {
        UsageSnapshot(
            fiveHour: UsageWindow(utilization: u, resetsAt: Date(timeIntervalSince1970: 1_781_000_000)),
            sevenDay: UsageWindow(utilization: u / 2, resetsAt: Date(timeIntervalSince1970: 1_781_500_000)),
            fetchedAt: Date(timeIntervalSince1970: 1_780_900_000))
    }

    func testPerProviderSnapshotRoundTrip() {
        let store = SharedStore(defaults: makeDefaults())
        XCTAssertNil(store.snapshot(for: .claude))
        XCTAssertNil(store.snapshot(for: .codex))
        let c = sampleSnap(62), x = sampleSnap(40)
        store.saveSnapshot(c, for: .claude)
        store.saveSnapshot(x, for: .codex)
        XCTAssertEqual(store.snapshot(for: .claude), c)
        XCTAssertEqual(store.snapshot(for: .codex), x)
    }

    func testPerProviderAuthAndAccent() {
        let store = SharedStore(defaults: makeDefaults())
        XCTAssertEqual(store.authState(for: .codex), .unknown)
        store.setAuthState(.ok, for: .claude)
        store.setAuthState(.needsLogin, for: .codex)
        XCTAssertEqual(store.authState(for: .claude), .ok)
        XCTAssertEqual(store.authState(for: .codex), .needsLogin)
        store.setAccentColorHex("#FF9500", for: .claude)
        store.setAccentColorHex("#30D158", for: .codex)
        XCTAssertEqual(store.accentColorHex(for: .claude), "#FF9500")
        XCTAssertEqual(store.accentColorHex(for: .codex), "#30D158")
    }

    func testOrgAndAccountId() {
        let store = SharedStore(defaults: makeDefaults())
        store.orgId = "org-1"
        store.accountId = "acct-1"
        XCTAssertEqual(store.orgId, "org-1")
        XCTAssertEqual(store.accountId, "acct-1")
    }

    func testLegacyMigrationCopiesToClaude() {
        let defaults = makeDefaults()
        let store = SharedStore(defaults: defaults)
        // Seed legacy (pre-provider) keys directly.
        let legacy = sampleSnap(70)
        defaults.set(try! JSONEncoder().encode(legacy), forKey: SharedStore.snapshotKey)
        defaults.set("ok", forKey: SharedStore.authStateKey)
        defaults.set("#AABBCC", forKey: SharedStore.accentColorHexKey)

        store.migrateLegacyKeysIfNeeded()

        XCTAssertEqual(store.snapshot(for: .claude), legacy)
        XCTAssertEqual(store.authState(for: .claude), .ok)
        XCTAssertEqual(store.accentColorHex(for: .claude), "#AABBCC")
    }
}
```

- [ ] **Step 2: Run, verify fail**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter SharedStoreTests`
Expected: FAIL — missing `snapshot(for:)` etc.

- [ ] **Step 3: Implement** — replace `SharedStore.swift` with:

```swift
import Foundation

public enum AuthState: String, Sendable {
    case unknown
    case ok
    case needsLogin = "needs_login"
}

/// Thin wrapper over a (shared App Group) UserDefaults. Provider-keyed. Injectable for tests.
public struct SharedStore {
    // Legacy (pre-provider) keys — kept for one-time migration.
    public static let snapshotKey = "usage.snapshot"
    public static let authStateKey = "usage.authState"
    public static let accentColorHexKey = "usage.accentColorHex"
    public static let orgIdKey = "usage.orgId"
    public static let accountIdKey = "usage.accountId"

    private let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }

    public static func appGroup() -> SharedStore? {
        guard let d = UserDefaults(suiteName: AppConfig.appGroupID) else { return nil }
        return SharedStore(defaults: d)
    }

    private func snapKey(_ p: Provider) -> String { "usage.snapshot.\(p.rawValue)" }
    private func authKey(_ p: Provider) -> String { "usage.authState.\(p.rawValue)" }
    private func accentKey(_ p: Provider) -> String { "usage.accentColorHex.\(p.rawValue)" }

    public func saveSnapshot(_ snapshot: UsageSnapshot, for p: Provider) {
        if let data = try? JSONEncoder().encode(snapshot) {
            defaults.set(data, forKey: snapKey(p))
        }
    }

    public func snapshot(for p: Provider) -> UsageSnapshot? {
        guard let data = defaults.data(forKey: snapKey(p)) else { return nil }
        return try? JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    public func authState(for p: Provider) -> AuthState {
        AuthState(rawValue: defaults.string(forKey: authKey(p)) ?? "") ?? .unknown
    }

    public func setAuthState(_ a: AuthState, for p: Provider) {
        defaults.set(a.rawValue, forKey: authKey(p))
    }

    public func accentColorHex(for p: Provider) -> String? {
        defaults.string(forKey: accentKey(p))
    }

    public func setAccentColorHex(_ hex: String?, for p: Provider) {
        defaults.set(hex, forKey: accentKey(p))
    }

    public var orgId: String? {
        get { defaults.string(forKey: Self.orgIdKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.orgIdKey) }
    }

    public var accountId: String? {
        get { defaults.string(forKey: Self.accountIdKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.accountIdKey) }
    }

    /// One-time copy of pre-provider global keys into the `.claude` slots.
    public func migrateLegacyKeysIfNeeded() {
        if defaults.data(forKey: snapKey(.claude)) == nil,
           let legacy = defaults.data(forKey: Self.snapshotKey) {
            defaults.set(legacy, forKey: snapKey(.claude))
        }
        if defaults.string(forKey: authKey(.claude)) == nil,
           let legacy = defaults.string(forKey: Self.authStateKey) {
            defaults.set(legacy, forKey: authKey(.claude))
        }
        if defaults.string(forKey: accentKey(.claude)) == nil,
           let legacy = defaults.string(forKey: Self.accentColorHexKey) {
            defaults.set(legacy, forKey: accentKey(.claude))
        }
    }
}
```

- [ ] **Step 4: Run, verify pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter SharedStoreTests`
Expected: PASS (4 tests).

- [ ] **Step 5: Run full Core suite** (other files don't depend on removed members yet, but confirm):

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Core/Sources/ClaudeUsageCore/SharedStore.swift Core/Tests/ClaudeUsageCoreTests/SharedStoreTests.swift
git commit -m "[refactor] Core: provider-keyed SharedStore + legacy migration

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 1.3: Provider config + strategy; generalize `UsageService` (App)

**Files:**
- Create: `App/ProviderConfig.swift`
- Create: `App/ClaudeFetchStrategy.swift`
- Modify: `App/UsageService.swift`

**Interfaces:**
- Produces:
  - `protocol ProviderFetchStrategy { func fetch(_ service: UsageService) async -> UsageFetchOutcome }`
  - `struct ProviderConfig { let provider: Provider; let displayName: String; let loginURL: URL; let defaultAccentHex: String; let strategy: ProviderFetchStrategy }`
  - `ProviderConfig.claude` static factory.
  - `UsageService(config:store:)`; `refresh() async -> UsageFetchOutcome`; exposes `jsFetch(path:) async -> JSResult?`, `evalJS(_:) async -> String?`, `var store`, `var provider`.
  - `ClaudeFetchStrategy` (the existing org→usage logic).
- Note: `UsageFetchOutcome` already exists in Core (success/needsLogin/transient).

- [ ] **Step 1: Create `App/ProviderConfig.swift`**

```swift
import Foundation
import ClaudeUsageCore

protocol ProviderFetchStrategy {
    /// Given a loaded service (webview on the provider origin), produce an outcome.
    func fetch(_ service: UsageService) async -> UsageFetchOutcome
}

struct ProviderConfig {
    let provider: Provider
    let displayName: String
    let loginURL: URL
    let defaultAccentHex: String
    let strategy: ProviderFetchStrategy

    static let claude = ProviderConfig(
        provider: .claude,
        displayName: "Claude",
        loginURL: URL(string: ClaudeAPI.base + "/")!,
        defaultAccentHex: "#FF9500",
        strategy: ClaudeFetchStrategy())
}
```

- [ ] **Step 2: Create `App/ClaudeFetchStrategy.swift`** (moves the existing org→usage logic out of `UsageService`):

```swift
import Foundation
import ClaudeUsageCore

struct ClaudeFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let store = service.store
        var org = store.orgId
        if org == nil {
            guard let r = await service.jsFetch(path: ClaudeAPI.orgsPath) else { return .transient("io") }
            switch UsageHTTP.classify(status: r.status, redirectedToLogin: r.toLogin, body: r.body) {
            case .needsLogin: return .needsLogin
            case .transient(let why): return .transient(why)
            case .success:
                guard let id = OrgSelector.selectOrgId(from: Data(r.body.utf8)) else {
                    return .transient("org-unknown")
                }
                org = id; store.orgId = id
            }
        }
        guard let r = await service.jsFetch(path: ClaudeAPI.usagePath(org: org!)) else { return .transient("io") }
        switch UsageHTTP.classify(status: r.status, redirectedToLogin: r.toLogin, body: r.body) {
        case .needsLogin: return .needsLogin
        case .transient(let why): return .transient(why)
        case .success:
            do { return .success(try UsageParser.parse(Data(r.body.utf8), now: Date())) }
            catch { return .transient("parse") }
        }
    }
}
```

- [ ] **Step 3: Rewrite `App/UsageService.swift`** to be config-driven (keeps the WKWebView mechanics; delegates fetching to the strategy; persists on success):

```swift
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
    private func waitForLoad() async {
        if isLoaded { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in loadContinuations.append(c) }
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
        let mine = records.filter { $0.displayName.contains(host.replacingOccurrences(of: "www.", with: "")) || host.contains($0.displayName) }
        await dataStore.removeData(ofTypes: types, for: mine)
        store.setAuthState(.needsLogin, for: provider)
    }
}
```

- [ ] **Step 4: Regenerate + build** (new files)

Run: `cd /Users/stanley/Downloads/08_Development_Projects/apple/claude-widget && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: FAIL — `AppModel`/`UsageWidgetView` still reference the old `UsageService.Result`, `harvestCredentials`, and non-keyed store. That's fixed in Tasks 1.4–1.5. (If you prefer a green build per task, do 1.3–1.5 as one commit; the plan keeps them separate for review but they compile together.)

> NOTE: Tasks 1.3, 1.4, 1.5 form one compile unit. Implement all three, then build once at the end of 1.5. Commit each individually after the 1.5 build passes, or squash — reviewer's choice.

- [ ] **Step 5: Commit**

```bash
git add App/ProviderConfig.swift App/ClaudeFetchStrategy.swift App/UsageService.swift
git commit -m "[refactor] app: config-driven UsageService + Claude fetch strategy

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 1.4: Multi-provider `AppModel` (App)

**Files:**
- Modify: `App/AppModel.swift`
- Modify: `App/Keychain.swift` (provider-keyed)

**Interfaces:**
- Consumes: `ProviderConfig`, `UsageService`, `SharedStore`, `UsageTint`.
- Produces on `AppModel`:
  - `let providers: [Provider]` (Phase 1: `[.claude]`)
  - `let services: [Provider: UsageService]`
  - `@Published var snapshots: [Provider: UsageSnapshot]`
  - `@Published var needsLogin: [Provider: Bool]`
  - `@Published var accents: [Provider: String]`
  - `@Published var lastError: [Provider: String]`
  - `func refresh(_ p: Provider) async`, `func refreshAll() async`
  - `func setAccent(_ hex: String, for: Provider)`, `func logout(_ p: Provider) async`
  - `func service(_ p: Provider) -> UsageService`
- `Keychain`: `saveCredentials(_:for:)`, `loadCredentials(for:)`, `deleteCredentials(for:)`; `Credentials` gains `var accountId: String? = nil`.

- [ ] **Step 1: Provider-key `Keychain.swift`** — replace it with:

```swift
import Foundation
import Security
import ClaudeUsageCore

struct Credentials: Codable {
    let cookieHeader: String
    let userAgent: String
    var accountId: String? = nil
}

enum Keychain {
    private static let service = "com.stanleyswiss.claudeusage.creds"

    static func saveCredentials(_ creds: Credentials, for provider: Provider) {
        guard let data = try? JSONEncoder().encode(creds) else { return }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func loadCredentials(for provider: Provider) -> Credentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    static func deleteCredentials(for provider: Provider) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ] as CFDictionary)
    }
}
```

- [ ] **Step 2: Rewrite `App/AppModel.swift`** (multi-provider; harvest moved here as a per-provider helper):

```swift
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

        let configs: [ProviderConfig] = [.claude]   // Phase 2 appends .codex
        self.providers = configs.map(\.provider)
        var svc: [Provider: UsageService] = [:]
        for c in configs { svc[c.provider] = UsageService(config: c, store: store) }
        self.services = svc

        for c in configs {
            snapshots[c.provider] = store.snapshot(for: c.provider)
            needsLogin[c.provider] = store.authState(for: c.provider) == .needsLogin
            accents[c.provider] = store.accentColorHex(for: c.provider) ?? c.defaultAccentHex
            svc[c.provider]?.loadSite()
        }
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
        await service.clearSession()
        Keychain.deleteCredentials(for: p)
        snapshots[p] = nil
        needsLogin[p] = true
        service.loadSite()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Harvest cookies + UA (Claude) for the background URLSession path.
    private func harvest(_ p: Provider) async {
        guard let service = services[p] else { return }
        let ua = await service.evalJS("return navigator.userAgent;")
        guard let ua, !ua.isEmpty else { return }
        let cookieStore = service.webView.configuration.websiteDataStore.httpCookieStore
        let cookies: [HTTPCookie] = await withCheckedContinuation { cont in
            cookieStore.getAllCookies { cont.resume(returning: $0) }
        }
        let host = service.config.loginURL.host ?? ""
        let mine = cookies.filter { host.contains($0.domain.replacingOccurrences(of: ".", with: "")) || $0.domain.contains(host.replacingOccurrences(of: "www.", with: "")) }
        guard !mine.isEmpty else { return }
        let header = mine.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        Keychain.saveCredentials(Credentials(cookieHeader: header, userAgent: ua, accountId: store.accountId), for: p)
    }
}
```

- [ ] **Step 3: Build** (with 1.3 + 1.5)

Run the regenerate + build from Task 1.5 Step 3.

- [ ] **Step 4: Commit**

```bash
git add App/AppModel.swift App/Keychain.swift
git commit -m "[refactor] app: multi-provider AppModel + provider-keyed Keychain

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 1.5: Update RootView, SettingsView, Widget to provider-keyed Claude (App + Widget)

**Files:**
- Modify: `App/RootView.swift`
- Modify: `App/SettingsView.swift`
- Modify: `App/ClaudeUsageApp.swift` (if it references old refresh — verify)
- Modify: `Widget/UsageProvider.swift`
- Modify: `Widget/UsageWidgetView.swift`

**Interfaces:**
- Consumes: `AppModel.snapshots/needsLogin/accents`, `model.refresh(_:)`, `model.setAccent(_:for:)`, `SharedStore.snapshot(for:)/authState(for:)/accentColorHex(for:)`.

- [ ] **Step 1: `RootView.swift`** — render Claude via the keyed model. Replace the file with:

```swift
import SwiftUI
import ClaudeUsageCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLogin = false

    private var claude: Provider { .claude }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let snap = model.snapshots[claude] {
                    WindowRow(title: "5H", window: snap.fiveHour, provider: claude)
                    WindowRow(title: "1W", window: snap.sevenDay, provider: claude)
                    Text("Updated \(snap.fetchedAt, style: .relative) ago")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "gauge.medium").font(.largeTitle)
                        Text("No data yet").font(.headline)
                        Text("Log in and refresh.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if let err = model.lastError[claude] {
                    Text("Last issue: \(err)").font(.caption2).foregroundStyle(.orange)
                }
                Button { Task { await model.refresh(claude) } } label: {
                    Label(model.isRefreshing ? "Refreshing…" : "Refresh now", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isRefreshing)

                Button { showLogin = true } label: {
                    Label((model.needsLogin[claude] ?? false) ? "Log in to Claude" : "Re-login to Claude",
                          systemImage: "person.crop.circle")
                }
                .font(.callout)
            }
            .padding()
            .navigationTitle("Claude Usage")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink { SettingsView() } label: { Image(systemName: "gear") }
                }
            }
            .onChange(of: model.needsLogin[claude] ?? false) { needs in if needs { showLogin = true } }
            .sheet(isPresented: $showLogin) {
                LoginSheet(webView: model.service(claude).webView) {
                    showLogin = false
                    Task { await model.refresh(claude) }
                }
            }
            .task {
                await model.refresh(claude)
                if model.snapshots[claude] == nil { showLogin = true }
            }
        }
    }
}

struct WindowRow: View {
    @EnvironmentObject var model: AppModel
    let title: String
    let window: UsageWindow
    let provider: Provider

    private var color: Color {
        UsageTint.resolve(utilization: window.utilization, hex: model.accents[provider])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(UsageFormat.percent(window.utilization)).font(.headline).foregroundStyle(color)
            }
            ProgressView(value: min(window.utilization, 100), total: 100).tint(color)
            Text("resets \(window.resetsAt, style: .relative)").font(.caption).foregroundStyle(.secondary)
        }
    }
}
```

- [ ] **Step 2: `SettingsView.swift`** — Claude status + accent via keyed model. Replace with:

```swift
import SwiftUI
import ClaudeUsageCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    private var claude: Provider { .claude }

    var body: some View {
        Form {
            Section("Status") {
                LabeledContent("Account", value: (model.needsLogin[claude] ?? false) ? "Logged out" : "Logged in")
                if let snap = model.snapshots[claude] {
                    LabeledContent("Last update") { Text(snap.fetchedAt, style: .relative) }
                }
                LabeledContent("Org id", value: model.store.orgId ?? "—")
            }
            Section("Appearance") {
                accentRow(for: claude, label: "Claude color")
            }
            Section("Account") {
                Button(role: .destructive) { Task { await model.logout(claude) } } label: {
                    Label("Log out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
            Section("About") {
                LabeledContent("App Group", value: AppConfig.appGroupID)
            }
        }
        .navigationTitle("Settings")
    }

    @ViewBuilder private func accentRow(for p: Provider, label: String) -> some View {
        let current = model.accents[p] ?? UsageTint.defaultAccentHex
        HStack(spacing: 14) {
            ForEach(UsageTint.presets, id: \.self) { hex in
                Circle().fill(Color(usageHex: hex) ?? .orange).frame(width: 28, height: 28)
                    .overlay(Circle().stroke(Color.primary,
                        lineWidth: current.caseInsensitiveCompare(hex) == .orderedSame ? 2 : 0))
                    .onTapGesture { model.setAccent(hex, for: p) }
            }
        }.padding(.vertical, 4)
        ColorPicker(label, selection: Binding(
            get: { Color(usageHex: current) ?? .orange },
            set: { model.setAccent($0.toHex() ?? UsageTint.defaultAccentHex, for: p) }))
        Text("Bars turn red at 90%+ regardless of this color.")
            .font(.caption2).foregroundStyle(.secondary)
    }
}
```

- [ ] **Step 3: `Widget/UsageProvider.swift`** — read the Claude snapshot via keyed store (still `StaticConfiguration` in Phase 1). Replace with:

```swift
import WidgetKit
import Foundation
import ClaudeUsageCore

struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: UsageSnapshot?
    let needsLogin: Bool
    let accentHex: String?

    static let sample = UsageEntry(
        date: Date(),
        snapshot: UsageSnapshot(
            fiveHour: UsageWindow(utilization: 62, resetsAt: Date(timeIntervalSinceNow: 2 * 3600 + 14 * 60)),
            sevenDay: UsageWindow(utilization: 38, resetsAt: Date(timeIntervalSinceNow: 4 * 86400)),
            fetchedAt: Date()),
        needsLogin: false, accentHex: nil)
}

struct UsageProvider: TimelineProvider {
    private func store() -> SharedStore? { SharedStore.appGroup() }
    func placeholder(in context: Context) -> UsageEntry { .sample }
    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(context.isPreview ? .sample : currentEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry()], policy: .after(Date(timeIntervalSinceNow: 15 * 60))))
    }
    private func currentEntry() -> UsageEntry {
        let s = store()
        return UsageEntry(date: Date(),
                          snapshot: s?.snapshot(for: .claude),
                          needsLogin: s?.authState(for: .claude) == .needsLogin,
                          accentHex: s?.accentColorHex(for: .claude))
    }
}
```

- [ ] **Step 4: `ClaudeUsageApp.swift`** — verify it compiles; if `BackgroundRefresh` is referenced there it's unchanged in Phase 1. No edit expected unless it calls removed members. (Background refresh still uses the old single-provider path until Task 2.7; it currently calls `SharedStore.appGroup()` + `Keychain.loadCredentials()` which changed signatures.)

  Update `App/BackgroundRefresh.swift` `runFetch()` to the keyed API (minimal Phase-1 change — keep Claude-only):

  Replace its `runFetch()` body's store/keychain calls:
  ```swift
  guard let store = SharedStore.appGroup(),
        let orgId = store.orgId,
        let creds = Keychain.loadCredentials(for: .claude) else { return false }
  let outcome = await UsageRemoteFetcher.fetchUsage(
      session: .shared, orgId: orgId,
      cookieHeader: creds.cookieHeader, userAgent: creds.userAgent, now: Date())
  switch outcome {
  case .success(let snap): store.saveSnapshot(snap, for: .claude); store.setAuthState(.ok, for: .claude); return true
  case .needsLogin: store.setAuthState(.needsLogin, for: .claude); return false
  case .transient: return false
  }
  ```

- [ ] **Step 5: `Widget/UsageWidgetView.swift`** — no structural change needed; it already takes `entry.accentHex` + `entry.snapshot`. Confirm it still compiles against the unchanged `UsageEntry` fields (snapshot, needsLogin, accentHex). No edit expected.

- [ ] **Step 6: Regenerate + build**

Run: `cd /Users/stanley/Downloads/08_Development_Projects/apple/claude-widget && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 7: Run full Core suite**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add App/RootView.swift App/SettingsView.swift App/BackgroundRefresh.swift Widget/UsageProvider.swift
git commit -m "[refactor] app+widget: read Claude via provider-keyed store (no behavior change)

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

**Phase 1 complete: behaves identically, internally provider-keyed.**

---

# PHASE 2 — Add Codex

### Task 2.1: ChatGPT constants + `CodexUsageParser` (Core)

**Files:**
- Modify: `Core/Sources/ClaudeUsageCore/Constants.swift`
- Create: `Core/Sources/ClaudeUsageCore/CodexUsageParser.swift`
- Test: `Core/Tests/ClaudeUsageCoreTests/CodexUsageParserTests.swift`

**Interfaces:**
- Produces:
  - `enum ChatGPTAPI { base, sessionPath, usagePath, usagePageURL, loginURL }`
  - `CodexUsageParser.parse(_ body: Data, now: Date) throws -> UsageSnapshot`

- [ ] **Step 1: Write the failing test** — `CodexUsageParserTests.swift`:

```swift
import XCTest
@testable import ClaudeUsageCore

final class CodexUsageParserTests: XCTestCase {
    func testParsesPrimaryAndSecondaryWindows() throws {
        // primary=5h, secondary=weekly; reset_at is epoch seconds.
        let body = Data("""
        {"rate_limit":{
          "primary_window":{"used_percent":17.5,"reset_at":1782064800},
          "secondary_window":{"used_percent":8,"reset_at":1782583200}},
          "plan_type":"pro"}
        """.utf8)
        let snap = try CodexUsageParser.parse(body, now: Date(timeIntervalSince1970: 1_782_000_000))
        XCTAssertEqual(snap.fiveHour.utilization, 17.5, accuracy: 0.001)
        XCTAssertEqual(snap.sevenDay.utilization, 8, accuracy: 0.001)
        XCTAssertEqual(snap.fiveHour.resetsAt, Date(timeIntervalSince1970: 1782064800))
        XCTAssertEqual(snap.sevenDay.resetsAt, Date(timeIntervalSince1970: 1782583200))
    }

    func testMissingRateLimitThrows() {
        XCTAssertThrowsError(try CodexUsageParser.parse(Data("{}".utf8), now: Date()))
    }

    func testMalformedThrows() {
        XCTAssertThrowsError(try CodexUsageParser.parse(Data("not json".utf8), now: Date()))
    }
}
```

- [ ] **Step 2: Run, verify fail**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter CodexUsageParserTests`
Expected: FAIL — `cannot find 'CodexUsageParser'`.

- [ ] **Step 3: Add constants** — append to `Constants.swift`:

```swift
public enum ChatGPTAPI {
    public static let base = "https://chatgpt.com"
    public static let sessionPath = "/api/auth/session"
    public static let usagePath = "/backend-api/wham/usage"
    public static let usagePageURL = base + "/codex/settings/usage"
    public static let loginURL = base + "/"
}
```

- [ ] **Step 4: Implement parser** — `CodexUsageParser.swift`:

```swift
import Foundation

/// Parses GET /backend-api/wham/usage (Codex rate limits) into a UsageSnapshot.
/// primary_window -> 5h, secondary_window -> weekly. reset_at is epoch seconds.
public enum CodexUsageParser {
    public static func parse(_ body: Data, now: Date) throws -> UsageSnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let rl = root["rate_limit"] as? [String: Any] else {
            throw UsageParseError.invalidJSON
        }
        return UsageSnapshot(
            fiveHour: try window(in: rl, key: "primary_window"),
            sevenDay: try window(in: rl, key: "secondary_window"),
            fetchedAt: now)
    }

    private static func window(in rl: [String: Any], key: String) throws -> UsageWindow {
        guard let obj = rl[key] as? [String: Any] else { throw UsageParseError.missingWindow(key) }
        let util = (obj["used_percent"] as? NSNumber)?.doubleValue ?? 0
        let reset: Date
        if let epoch = (obj["reset_at"] as? NSNumber)?.doubleValue {
            reset = Date(timeIntervalSince1970: epoch)
        } else {
            reset = Date(timeIntervalSince1970: 0)
        }
        return UsageWindow(utilization: util, resetsAt: reset)
    }
}
```

- [ ] **Step 5: Run, verify pass**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter CodexUsageParserTests`
Expected: PASS (3).

- [ ] **Step 6: Commit**

```bash
git add Core/Sources/ClaudeUsageCore/Constants.swift Core/Sources/ClaudeUsageCore/CodexUsageParser.swift Core/Tests/ClaudeUsageCoreTests/CodexUsageParserTests.swift
git commit -m "[feat] Core: ChatGPT constants + CodexUsageParser (wham/usage)

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.2: `CodexUsageRequest` builder (Core)

**Files:**
- Create: `Core/Sources/ClaudeUsageCore/CodexUsageRequest.swift`
- Test: `Core/Tests/ClaudeUsageCoreTests/CodexUsageRequestTests.swift`

**Interfaces:**
- Produces: `CodexUsageRequest.build(accountId: String, token: String) -> URLRequest`.

- [ ] **Step 1: Write failing test** — `CodexUsageRequestTests.swift`:

```swift
import XCTest
@testable import ClaudeUsageCore

final class CodexUsageRequestTests: XCTestCase {
    func testBuildHeadersAndURL() {
        let req = CodexUsageRequest.build(accountId: "acct-9", token: "tok-1")
        XCTAssertEqual(req.url?.absoluteString, "https://chatgpt.com/backend-api/wham/usage")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok-1")
        XCTAssertEqual(req.value(forHTTPHeaderField: "ChatGPT-Account-Id"), "acct-9")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Accept"), "application/json")
    }
}
```

- [ ] **Step 2: Run, verify fail**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core --filter CodexUsageRequestTests`
Expected: FAIL.

- [ ] **Step 3: Implement** — `CodexUsageRequest.swift`:

```swift
import Foundation

public enum CodexUsageRequest {
    public static func build(accountId: String, token: String) -> URLRequest {
        var req = URLRequest(url: URL(string: ChatGPTAPI.base + ChatGPTAPI.usagePath)!)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(accountId, forHTTPHeaderField: "ChatGPT-Account-Id")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(ChatGPTAPI.base + "/", forHTTPHeaderField: "Referer")
        return req
    }
}
```

- [ ] **Step 4: Run, verify pass + full suite**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core`
Expected: PASS (all).

- [ ] **Step 5: Commit**

```bash
git add Core/Sources/ClaudeUsageCore/CodexUsageRequest.swift Core/Tests/ClaudeUsageCoreTests/CodexUsageRequestTests.swift
git commit -m "[feat] Core: CodexUsageRequest builder for background fetch

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.3: `CodexFetchStrategy` + register Codex provider (App)

**Files:**
- Create: `App/CodexFetchStrategy.swift`
- Modify: `App/ProviderConfig.swift` (add `.codex`)
- Modify: `App/AppModel.swift` (configs include `.codex`)

**Interfaces:**
- Consumes: `UsageService.jsFetch`, `evalJS`, `CodexUsageParser`, `ChatGPTAPI`.
- Produces: `CodexFetchStrategy: ProviderFetchStrategy`, `ProviderConfig.codex`.

- [ ] **Step 1: Create `App/CodexFetchStrategy.swift`**

```swift
import Foundation
import ClaudeUsageCore

/// Codex fetch: mint a Bearer token from the chatgpt.com session, read the
/// account id, then GET /backend-api/wham/usage. Falls back to scraping the
/// usage page DOM if the JSON call fails.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        // 1) session token + account id, in-page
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
                if status == 200, let body = obj["body"] as? String {
                    if let snap = try? CodexUsageParser.parse(Data(body.utf8), now: Date()) {
                        return .success(snap)
                    }
                }
                if status == 401 || status == 403 {
                    // token rejected — try the scrape fallback before declaring needsLogin
                    if let snap = await scrape(service) { return .success(snap) }
                    return .needsLogin
                }
            }
            if let err = obj["error"] as? String {
                if err == "session-401" || err == "session-403" || err == "no-token" { return .needsLogin }
            }
        }
        // Anything else: try scrape, else transient.
        if let snap = await scrape(service) { return .success(snap) }
        return .transient("codex-io")
    }

    /// Fallback: load the usage page and scrape the two percentages + resets.
    private func scrape(_ service: UsageService) async -> UsageSnapshot? {
        // Navigate to the usage page and read rendered text.
        await service.loadPage(URL(string: ChatGPTAPI.usagePageURL)!)
        let js = """
        const txt = document.body.innerText;
        const pcts = [...txt.matchAll(/(\\d{1,3})%/g)].map(m => parseInt(m[1]));
        return JSON.stringify({ pcts: pcts });
        """
        guard let raw = await service.evalJS(js),
              let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let pcts = obj["pcts"] as? [Int], pcts.count >= 2 else { return nil }
        // Best-effort: first two percentages are 5h then weekly; resets unknown from scrape.
        let now = Date()
        return UsageSnapshot(
            fiveHour: UsageWindow(utilization: Double(pcts[0]), resetsAt: now.addingTimeInterval(5 * 3600)),
            sevenDay: UsageWindow(utilization: Double(pcts[1]), resetsAt: now.addingTimeInterval(7 * 86400)),
            fetchedAt: now)
    }
}
```

- [ ] **Step 2: Add `loadPage(_:)` to `UsageService`** (used by the scrape fallback) — in `App/UsageService.swift`, after `loadSite()`:

```swift
    /// Loads a specific URL and waits for it (used by provider strategies, e.g. Codex scrape).
    func loadPage(_ url: URL) async {
        isLoaded = false
        webView.load(URLRequest(url: url))
        await waitForLoad()
    }
```

(Change `waitForLoad()` from `private` to `func waitForLoad()` so the strategy-driven `loadPage` can await it; it's already used internally.)

- [ ] **Step 3: Add `.codex` to `ProviderConfig.swift`**

```swift
    static let codex = ProviderConfig(
        provider: .codex,
        displayName: "Codex",
        loginURL: URL(string: ChatGPTAPI.loginURL)!,
        defaultAccentHex: "#30D158",
        strategy: CodexFetchStrategy())
```

- [ ] **Step 4: Register Codex in `AppModel.init`** — change the configs line:

```swift
        let configs: [ProviderConfig] = [.claude, .codex]
```

- [ ] **Step 5: Regenerate + build**

Run: `cd /Users/stanley/Downloads/08_Development_Projects/apple/claude-widget && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 6: Commit**

```bash
git add App/CodexFetchStrategy.swift App/ProviderConfig.swift App/AppModel.swift App/UsageService.swift
git commit -m "[feat] app: Codex fetch strategy (session->token->wham/usage, scrape fallback)

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.4: Codex login + status + accent in app UI (App)

**Files:**
- Modify: `App/RootView.swift` (Codex login surface)
- Modify: `App/SettingsView.swift` (Codex status + accent)

**Interfaces:** Consumes the per-provider `AppModel` API already built.

- [ ] **Step 1: `RootView.swift`** — add a Codex login row + Codex snapshot block below Claude. After the Claude `WindowRow`s and before the refresh button, add a Codex section, and a second login button. Insert into the `VStack`:

```swift
                if let cx = model.snapshots[.codex] {
                    Divider()
                    Text("Codex").font(.caption).bold().foregroundStyle(.secondary)
                    WindowRow(title: "5H", window: cx.fiveHour, provider: .codex)
                    WindowRow(title: "1W", window: cx.sevenDay, provider: .codex)
                }
```

And add, next to the Claude login button:

```swift
                Button { showCodexLogin = true } label: {
                    Label((model.needsLogin[.codex] ?? false) ? "Log in to ChatGPT" : "Re-login to ChatGPT",
                          systemImage: "person.crop.circle.badge.plus")
                }
                .font(.callout)
```

Add `@State private var showCodexLogin = false` and a second sheet:

```swift
            .sheet(isPresented: $showCodexLogin) {
                LoginSheet(webView: model.service(.codex).webView) {
                    showCodexLogin = false
                    Task { await model.refresh(.codex) }
                }
            }
```

And refresh both providers in `.task`:

```swift
            .task {
                await model.refresh(.claude)
                await model.refresh(.codex)
                if model.snapshots[.claude] == nil { showLogin = true }
            }
```

- [ ] **Step 2: `SettingsView.swift`** — add a Codex status block + Codex accent row. Add to the form (after the Claude sections):

```swift
            Section("Codex") {
                LabeledContent("Account", value: (model.needsLogin[.codex] ?? false) ? "Logged out" : "Logged in")
                if let snap = model.snapshots[.codex] {
                    LabeledContent("Last update") { Text(snap.fetchedAt, style: .relative) }
                }
                Button(role: .destructive) { Task { await model.logout(.codex) } } label: {
                    Label("Log out of ChatGPT", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
```

And add a Codex accent row inside the existing `Appearance` section:

```swift
                accentRow(for: .codex, label: "Codex color")
```

- [ ] **Step 3: Build**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 4: Commit**

```bash
git add App/RootView.swift App/SettingsView.swift
git commit -m "[feat] app: Codex login, status, and accent in the UI

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.5: Per-widget configuration + provider-aware views (Widget) — iOS 17 bump

**Files:**
- Modify: `project.yml` (deploymentTarget iOS 17)
- Create: `Widget/ProviderChoiceIntent.swift`
- Modify: `Widget/UsageProvider.swift` (→ `AppIntentTimelineProvider`)
- Modify: `Widget/WidgetBundle.swift` (→ `AppIntentConfiguration`)
- Modify: `Widget/UsageWidgetView.swift` (provider-aware + "both" layouts)

**Interfaces:**
- Produces: `ProviderChoice: String, AppEnum { claude, codex, both }`; `ProviderSelectionIntent: WidgetConfigurationIntent`; `UsageEntry` carrying both snapshots + the choice + both accents.

- [ ] **Step 1: Bump deployment target** in `project.yml`:

```yaml
  deploymentTarget:
    iOS: "17.0"
```

- [ ] **Step 2: Create `Widget/ProviderChoiceIntent.swift`**

```swift
import AppIntents
import WidgetKit

enum ProviderChoice: String, AppEnum {
    case claude, codex, both
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Provider" }
    static var caseDisplayRepresentations: [ProviderChoice: DisplayRepresentation] {
        [.claude: "Claude", .codex: "Codex", .both: "Both"]
    }
}

struct ProviderSelectionIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Choose provider" }
    static var description: IntentDescription { "Show Claude, Codex, or both." }

    @Parameter(title: "Provider", default: .claude)
    var provider: ProviderChoice
}
```

- [ ] **Step 3: Rewrite `Widget/UsageProvider.swift`** as an `AppIntentTimelineProvider`:

```swift
import WidgetKit
import Foundation
import ClaudeUsageCore

struct UsageEntry: TimelineEntry {
    let date: Date
    let choice: ProviderChoice
    let claude: UsageSnapshot?
    let codex: UsageSnapshot?
    let claudeNeedsLogin: Bool
    let codexNeedsLogin: Bool
    let claudeAccent: String?
    let codexAccent: String?

    static let sample = UsageEntry(
        date: Date(), choice: .claude,
        claude: UsageSnapshot(
            fiveHour: UsageWindow(utilization: 62, resetsAt: Date(timeIntervalSinceNow: 2*3600+14*60)),
            sevenDay: UsageWindow(utilization: 38, resetsAt: Date(timeIntervalSinceNow: 4*86400)),
            fetchedAt: Date()),
        codex: UsageSnapshot(
            fiveHour: UsageWindow(utilization: 21, resetsAt: Date(timeIntervalSinceNow: 3*3600)),
            sevenDay: UsageWindow(utilization: 9, resetsAt: Date(timeIntervalSinceNow: 5*86400)),
            fetchedAt: Date()),
        claudeNeedsLogin: false, codexNeedsLogin: false,
        claudeAccent: nil, codexAccent: "#30D158")
}

struct UsageProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { .sample }

    func snapshot(for configuration: ProviderSelectionIntent, in context: Context) async -> UsageEntry {
        context.isPreview ? .sample : currentEntry(configuration.provider)
    }

    func timeline(for configuration: ProviderSelectionIntent, in context: Context) async -> Timeline<UsageEntry> {
        Timeline(entries: [currentEntry(configuration.provider)],
                 policy: .after(Date(timeIntervalSinceNow: 15 * 60)))
    }

    private func currentEntry(_ choice: ProviderChoice) -> UsageEntry {
        let s = SharedStore.appGroup()
        return UsageEntry(
            date: Date(), choice: choice,
            claude: s?.snapshot(for: .claude),
            codex: s?.snapshot(for: .codex),
            claudeNeedsLogin: s?.authState(for: .claude) == .needsLogin,
            codexNeedsLogin: s?.authState(for: .codex) == .needsLogin,
            claudeAccent: s?.accentColorHex(for: .claude),
            codexAccent: s?.accentColorHex(for: .codex))
    }
}
```

- [ ] **Step 4: Rewrite `Widget/WidgetBundle.swift`** to use `AppIntentConfiguration`:

```swift
import WidgetKit
import SwiftUI
import ClaudeUsageCore

@main
struct ClaudeUsageWidgetBundle: WidgetBundle {
    var body: some Widget { UsageWidget() }
}

struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: AppConfig.widgetKind,
                               intent: ProviderSelectionIntent.self,
                               provider: UsageProvider()) { entry in
            UsageWidgetView(entry: entry)
        }
        .configurationDisplayName("Claude / Codex Usage")
        .description("Your 5-hour and weekly usage.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}
```

(If `WidgetBundle.swift` currently defines the widget differently, replace its widget definition with the above. Keep only one `@main`.)

- [ ] **Step 5: Rewrite `Widget/UsageWidgetView.swift`** to be provider-aware with "both" layouts. Full file:

```swift
import WidgetKit
import SwiftUI
import ClaudeUsageCore

private struct ContainerBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) { content.containerBackground(for: .widget) { Color(.systemBackground) } }
        else { content }
    }
}

struct UsageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry

    var body: some View {
        content.modifier(ContainerBackground()).widgetURL(URL(string: AppConfig.deepLinkURL))
    }

    private var showClaude: Bool { entry.choice == .claude || entry.choice == .both }
    private var showCodex: Bool { entry.choice == .codex || entry.choice == .both }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemSmall:          smallView
        case .systemMedium:         mediumView
        case .accessoryRectangular: rectView
        case .accessoryCircular:    circularView
        default:                    smallView
        }
    }

    // MARK: home

    @ViewBuilder private var smallView: some View {
        if entry.choice == .both {
            VStack(alignment: .leading, spacing: 8) {
                if let c = entry.claude { ProviderLine(mark: "✳", label: "CLAUDE", snap: c, accent: entry.claudeAccent) }
                if let x = entry.codex  { ProviderLine(mark: "◆", label: "CODEX",  snap: x, accent: entry.codexAccent) }
            }.padding(12)
        } else if showClaude, let c = entry.claude {
            ProviderBlock(mark: "✳", label: "CLAUDE", snap: c, accent: entry.claudeAccent)
        } else if showCodex, let x = entry.codex {
            ProviderBlock(mark: "◆", label: "CODEX", snap: x, accent: entry.codexAccent)
        } else { NeedsLogin() }
    }

    @ViewBuilder private var mediumView: some View {
        HStack(spacing: 12) {
            if showClaude { mediumColumn(entry.claude, mark: "✳", label: "CLAUDE", accent: entry.claudeAccent) }
            if showClaude && showCodex { Divider() }
            if showCodex { mediumColumn(entry.codex, mark: "◆", label: "CODEX", accent: entry.codexAccent) }
        }.padding(14)
    }

    @ViewBuilder private func mediumColumn(_ snap: UsageSnapshot?, mark: String, label: String, accent: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text("\(mark)\u{FE0E} ").foregroundColor(UsageTint.color(hex: accent)) + Text(label).foregroundColor(.secondary))
                .font(.caption2).bold()
            if let snap {
                Bar(title: "5H", window: snap.fiveHour, accent: accent)
                Bar(title: "1W", window: snap.sevenDay, accent: accent)
            } else { Text("Tap to log in").font(.caption2).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: lock screen

    @ViewBuilder private var rectView: some View {
        VStack(alignment: .leading, spacing: 2) {
            if entry.choice == .both {
                if let c = entry.claude { Text("Claude 5H \(UsageFormat.percent(c.fiveHour.utilization)) · 1W \(UsageFormat.percent(c.sevenDay.utilization))").font(.caption2) }
                if let x = entry.codex  { Text("Codex 5H \(UsageFormat.percent(x.fiveHour.utilization)) · 1W \(UsageFormat.percent(x.sevenDay.utilization))").font(.caption2) }
            } else if showCodex, let x = entry.codex {
                Text("Codex").font(.caption2).bold()
                Text("5H \(UsageFormat.percent(x.fiveHour.utilization)) · 1W \(UsageFormat.percent(x.sevenDay.utilization))").font(.caption)
            } else if let c = entry.claude {
                Text("Claude").font(.caption2).bold()
                Text("5H \(UsageFormat.percent(c.fiveHour.utilization)) · 1W \(UsageFormat.percent(c.sevenDay.utilization))").font(.caption)
            } else { Text("Tap to log in").font(.caption2) }
        }
    }

    @ViewBuilder private var circularView: some View {
        // A circle can't show two providers; "both" falls back to Claude's 5H.
        let snap = (showClaude ? entry.claude : nil) ?? entry.codex
        if let w = snap?.fiveHour {
            Gauge(value: min(w.utilization, 100), in: 0...100) { Text("5H") }
                currentValueLabel: { Text("\(Int(w.utilization.rounded()))") }
                .gaugeStyle(.accessoryCircularCapacity)
        } else { Image(systemName: "person.crop.circle.badge.exclamationmark") }
    }
}

// MARK: shared pieces

private struct NeedsLogin: View {
    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
            Text("Tap to log in").font(.caption2)
        }
    }
}

private struct Bar: View {
    let title: String
    let window: UsageWindow
    let accent: String?
    private var color: Color { UsageTint.resolve(utilization: window.utilization, hex: accent) }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).bold()
                Spacer()
                Text(UsageFormat.percent(window.utilization)).font(.caption).bold().foregroundStyle(color)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color).frame(width: geo.size.width * min(window.utilization, 100) / 100)
                }
            }.frame(height: 6)
        }
    }
}

private struct ProviderBlock: View {
    let mark: String; let label: String; let snap: UsageSnapshot; let accent: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text("\(mark)\u{FE0E} ").foregroundColor(UsageTint.color(hex: accent)) + Text(label).foregroundColor(.secondary))
                .font(.caption2).bold()
            Bar(title: "5H", window: snap.fiveHour, accent: accent)
            Bar(title: "1W", window: snap.sevenDay, accent: accent)
        }.padding(12)
    }
}

private struct ProviderLine: View {
    let mark: String; let label: String; let snap: UsageSnapshot; let accent: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            (Text("\(mark)\u{FE0E} ").foregroundColor(UsageTint.color(hex: accent)) + Text(label).foregroundColor(.secondary))
                .font(.caption2).bold()
            Text("5H \(UsageFormat.percent(snap.fiveHour.utilization)) · WK \(UsageFormat.percent(snap.sevenDay.utilization))")
                .font(.caption2).foregroundStyle(UsageTint.color(hex: accent))
        }
    }
}
```

- [ ] **Step 6: Regenerate + build**

Run: `cd /Users/stanley/Downloads/08_Development_Projects/apple/claude-widget && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodegen generate && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 7: Commit**

```bash
git add project.yml Widget/ProviderChoiceIntent.swift Widget/UsageProvider.swift Widget/WidgetBundle.swift Widget/UsageWidgetView.swift
git commit -m "[feat] widget: per-widget provider config (AppIntent) + both layouts; iOS 17

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.6: Background refresh for both providers (App)

**Files:**
- Modify: `App/BackgroundRefresh.swift`

**Interfaces:** Consumes `Keychain.loadCredentials(for:)`, `UsageRemoteFetcher` (Claude), `CodexUsageRequest` + `CodexUsageParser` (Codex), provider-keyed `SharedStore`.

- [ ] **Step 1: Rewrite `runFetch()`** to loop providers. Replace the `runFetch()` in `App/BackgroundRefresh.swift`:

```swift
    private static func runFetch() async -> Bool {
        guard let store = SharedStore.appGroup() else { return false }
        var anySuccess = false
        for provider in Provider.allCases {
            guard let creds = Keychain.loadCredentials(for: provider) else { continue }
            let outcome = await fetchOne(provider, creds: creds, store: store)
            switch outcome {
            case .success(let snap):
                store.saveSnapshot(snap, for: provider); store.setAuthState(.ok, for: provider); anySuccess = true
            case .needsLogin:
                store.setAuthState(.needsLogin, for: provider)
            case .transient:
                break
            }
        }
        return anySuccess
    }

    private static func fetchOne(_ provider: Provider, creds: Credentials, store: SharedStore) async -> UsageFetchOutcome {
        switch provider {
        case .claude:
            guard let orgId = store.orgId else { return .transient("no-org") }
            return await UsageRemoteFetcher.fetchUsage(
                session: .shared, orgId: orgId,
                cookieHeader: creds.cookieHeader, userAgent: creds.userAgent, now: Date())
        case .codex:
            return await fetchCodex(creds: creds, store: store)
        }
    }

    /// Codex background: cookies -> /api/auth/session (token) -> /wham/usage.
    private static func fetchCodex(creds: Credentials, store: SharedStore) async -> UsageFetchOutcome {
        var sessionReq = URLRequest(url: URL(string: ChatGPTAPI.base + ChatGPTAPI.sessionPath)!)
        sessionReq.setValue(creds.cookieHeader, forHTTPHeaderField: "Cookie")
        sessionReq.setValue(creds.userAgent, forHTTPHeaderField: "User-Agent")
        sessionReq.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (sData, sResp) = try? await URLSession.shared.data(for: sessionReq),
              (sResp as? HTTPURLResponse)?.statusCode == 200,
              let sObj = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
              let token = sObj["accessToken"] as? String, !token.isEmpty else {
            return .needsLogin
        }
        let accountId = creds.accountId ?? store.accountId ?? ""
        let req = CodexUsageRequest.build(accountId: accountId, token: token)
        var authedReq = req
        authedReq.setValue(creds.cookieHeader, forHTTPHeaderField: "Cookie")
        authedReq.setValue(creds.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (uData, uResp) = try? await URLSession.shared.data(for: authedReq) else { return .transient("io") }
        let status = (uResp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { return .needsLogin }
        guard status == 200, let snap = try? CodexUsageParser.parse(uData, now: Date()) else { return .transient("codex-\(status)") }
        return .success(snap)
    }
```

- [ ] **Step 2: Build**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 3: Commit**

```bash
git add App/BackgroundRefresh.swift
git commit -m "[feat] app: background refresh for both providers (Codex via session->token)

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

---

### Task 2.7: Full verification + on-device validation checklist

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Full Core suite**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Core`
Expected: PASS — 34 original + Provider/SharedStore/CodexUsageParser/CodexUsageRequest additions.

- [ ] **Step 2: Clean app build**

Run: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project ClaudeUsage.xcodeproj -scheme ClaudeUsage -destination 'generic/platform=iOS Simulator' clean build`
Expected: `BUILD SUCCEEDED`.

- [ ] **Step 3: Update `README.md`** — note multi-provider, the iOS 17 floor, per-widget config, and the Codex data path. Add a "Providers" subsection:

```markdown
## Providers

Shows usage for **Claude** and **Codex** (the ChatGPT-plan coding allowance).
Each placed widget is configured individually (long-press → Edit Widget) to show
Claude, Codex, or both. Requires iOS 17+. Log in to each service once in the app
(email / Apple for Claude; your normal ChatGPT login for Codex). Codex usage is
read from `chatgpt.com/backend-api/wham/usage` via your logged-in session (no
OpenAI message-cap data is available — only the Codex rate-limit windows).
```

- [ ] **Step 4: ON-DEVICE VALIDATION (manual — user, in Xcode). This is the gate before any GitHub push.**
  - Build to iPhone. Log in to Claude → 5H/7D appear (unchanged from before).
  - Log in to ChatGPT → confirm Codex 5H/weekly appear in the app. **This proves the `/wham/usage` 200-vs-403 question** — if Codex shows numbers, Route B works; if it only fills after a moment via the scrape fallback, note that.
  - Add a widget, long-press → Edit Widget → switch Provider between Claude / Codex / Both; confirm each renders (small/medium/lock-screen).
  - Set distinct accent colors per provider in Settings; confirm widgets recolor.
  - Background: after a successful foreground refresh of both, background the app and confirm over time both update.

- [ ] **Step 5: Commit (local only — DO NOT PUSH)**

```bash
git add README.md
git commit -m "[docs] README: multi-provider (Claude + Codex), per-widget config, iOS 17

Co-Authored-By: Claude Opus 4.8 <noreply@anthropic.com>"
```

- [ ] **Step 6: STOP.** Report results to the user. Merge to `master` / push / upstream PR happen ONLY after the user confirms on-device validation passed.

---

## Self-Review

**Spec coverage:**
- Provider enum → Task 1.1. ✓
- Provider-keyed store + migration → Task 1.2. ✓
- Provider config/strategy + generalized service → Task 1.3. ✓
- Multi-provider AppModel + per-provider Keychain → Task 1.4. ✓
- Provider-keyed Root/Settings/Widget (Claude unchanged) → Task 1.5. ✓
- ChatGPT constants + CodexUsageParser (epoch reset) → Task 2.1. ✓
- CodexUsageRequest → Task 2.2. ✓
- CodexFetchStrategy (session→token→wham, scrape fallback) + register → Task 2.3. ✓
- Codex login/status/accent UI → Task 2.4. ✓
- AppIntentConfiguration per-widget + both layouts + iOS 17 bump → Task 2.5. ✓
- Background refresh both providers (Codex two-hop) → Task 2.6. ✓
- Verification + README + on-device gate + no-push → Task 2.7. ✓
- Out-of-scope (ChatGPT message caps, OAuth) → not built, noted in README. ✓

**Placeholder scan:** none — every code step has full code. ✓

**Type consistency:** `Provider` (.claude/.codex); `snapshot(for:)`/`saveSnapshot(_:for:)`/`authState(for:)`/`setAuthState(_:for:)`/`accentColorHex(for:)`/`setAccentColorHex(_:for:)`/`migrateLegacyKeysIfNeeded` consistent across SharedStore↔AppModel↔UsageProvider; `UsageFetchOutcome` reused as service Result; `ProviderConfig`/`ProviderFetchStrategy.fetch(_:)`/`ClaudeFetchStrategy`/`CodexFetchStrategy` consistent; `UsageService(config:store:)` + `jsFetch`/`evalJS`/`loadPage`/`store`/`provider` used consistently; `Keychain.{save,load,delete}Credentials(...for:)` + `Credentials(cookieHeader:userAgent:accountId:)`; `CodexUsageParser.parse(_:now:)`, `CodexUsageRequest.build(accountId:token:)`, `ChatGPTAPI.*`; widget `ProviderChoice`/`ProviderSelectionIntent`/`UsageEntry` fields consistent across provider/view/bundle. ✓

**Note on Phase 1 compile unit:** Tasks 1.3–1.5 compile together; build once at the end of 1.5 (called out in Task 1.3 Step 4).
