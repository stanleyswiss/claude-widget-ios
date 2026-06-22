import Foundation
import ClaudeUsageCore

/// Codex usage via the CLI OAuth token (pasted from ~/.codex/auth.json). The web
/// surfaces are unreachable (sentinel-gated API, no scrapeable usage page), so
/// this ignores the WebView entirely and calls the API through CodexUsageClient.
struct CodexFetchStrategy: ProviderFetchStrategy {
    func fetch(_ service: UsageService) async -> UsageFetchOutcome {
        let outcome = await CodexUsageClient.fetch()
        if case .success = outcome, let acct = CodexTokenStore.load()?.accountId {
            service.store.accountId = acct
        }
        return outcome
    }
}
