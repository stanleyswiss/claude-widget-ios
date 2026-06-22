import Foundation
import ClaudeUsageCore

/// Fetches Codex usage with the stored OAuth token, refreshing on 401 and
/// persisting the rotated token. Shared by the foreground strategy and the
/// background task (no WebView needed).
enum CodexUsageClient {
    static func fetch(session: URLSession = .shared, now: () -> Date = Date.init) async -> UsageFetchOutcome {
        guard let token = CodexTokenStore.load() else { return .needsLogin }

        switch await call(session: session, token: token, now: now()) {
        case .ok(let snap): return .success(snap)
        case .failed(let why): return .transient(why)
        case .unauthorized: break
        }

        // Token expired → refresh and retry once.
        guard !token.refreshToken.isEmpty,
              let refreshed = await refresh(session: session, token: token) else { return .needsLogin }
        CodexTokenStore.save(refreshed)

        switch await call(session: session, token: refreshed, now: now()) {
        case .ok(let snap): return .success(snap)
        case .unauthorized: return .needsLogin
        case .failed(let why): return .transient(why)
        }
    }

    private enum CallResult { case ok(UsageSnapshot); case unauthorized; case failed(String) }

    private static func call(session: URLSession, token: CodexToken, now: Date) async -> CallResult {
        let req = CodexUsageRequest.build(accountId: token.accountId, token: token.accessToken)
        guard let (data, resp) = try? await session.data(for: req) else { return .failed("cx-io") }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { return .unauthorized }
        guard status == 200, let snap = try? CodexUsageParser.parse(data, now: now) else { return .failed("cx-\(status)") }
        return .ok(snap)
    }

    private static func refresh(session: URLSession, token: CodexToken) async -> CodexToken? {
        let req = CodexAuth.refreshRequest(refreshToken: token.refreshToken)
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return CodexAuth.parseRefresh(data, previous: token)
    }
}
