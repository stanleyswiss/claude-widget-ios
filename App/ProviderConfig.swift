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

    static let codex = ProviderConfig(
        provider: .codex,
        displayName: "Codex",
        loginURL: URL(string: ChatGPTAPI.loginURL)!,
        defaultAccentHex: "#30D158",
        strategy: CodexFetchStrategy())
}
