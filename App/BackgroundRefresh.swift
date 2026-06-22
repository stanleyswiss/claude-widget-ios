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

    /// Pure-network refresh (no WebKit). Claude replays harvested cookies; Codex
    /// uses its stored OAuth token. Transient failures keep the last snapshot.
    private static func runFetch() async -> Bool {
        guard let store = SharedStore.appGroup() else { return false }
        var anySuccess = false

        if let creds = Keychain.loadCredentials(for: .claude), let orgId = store.orgId {
            let outcome = await UsageRemoteFetcher.fetchUsage(
                session: .shared, orgId: orgId,
                cookieHeader: creds.cookieHeader, userAgent: creds.userAgent, now: Date())
            anySuccess = apply(outcome, to: .claude, store: store) || anySuccess
        }

        if CodexTokenStore.load() != nil {
            let outcome = await CodexUsageClient.fetch()
            anySuccess = apply(outcome, to: .codex, store: store) || anySuccess
        }

        return anySuccess
    }

    private static func apply(_ outcome: UsageFetchOutcome, to p: Provider, store: SharedStore) -> Bool {
        switch outcome {
        case .success(let snap):
            store.saveSnapshot(snap, for: p); store.setAuthState(.ok, for: p); return true
        case .needsLogin:
            store.setAuthState(.needsLogin, for: p); return false
        case .transient:
            return false // keep last snapshot, leave authState untouched
        }
    }
}
