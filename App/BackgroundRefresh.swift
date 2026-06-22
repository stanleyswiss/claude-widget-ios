import Foundation
import BackgroundTasks
import WidgetKit
import ClaudeUsageCore

enum BackgroundRefresh {
    static let taskID = AppConfig.bgRefreshTaskID

    /// Call once, before the app finishes launching.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            guard let refresh = task as? BGAppRefreshTask else { return }
            handle(refresh)
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func handle(_ task: BGAppRefreshTask) {
        schedule() // chain the next one

        let work = Task {
            let ok = await runFetch()
            WidgetCenter.shared.reloadAllTimelines()
            task.setTaskCompleted(success: ok)
        }
        task.expirationHandler = { work.cancel() }
    }

    /// Cookie-based fetch (no WebKit) for every provider with stored credentials.
    /// Keeps the last snapshot on a transient failure so a Cloudflare lapse never
    /// shows a false "tap to log in".
    private static func runFetch() async -> Bool {
        guard let store = SharedStore.appGroup() else { return false }
        var anySuccess = false
        for provider in Provider.allCases {
            // Codex usage requires the rendered SPA (sentinel-gated API), so it
            // can't be fetched headlessly — it only updates on app open.
            if provider == .codex { continue }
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
        var req = CodexUsageRequest.build(accountId: accountId, token: token)
        req.setValue(creds.cookieHeader, forHTTPHeaderField: "Cookie")
        req.setValue(creds.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (uData, uResp) = try? await URLSession.shared.data(for: req) else { return .transient("io") }
        let status = (uResp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { return .needsLogin }
        guard status == 200, let snap = try? CodexUsageParser.parse(uData, now: Date()) else { return .transient("codex-\(status)") }
        return .success(snap)
    }
}
