import Foundation
import ClaudeUsageCore

protocol ProviderFetchStrategy {
    /// Given a loaded service (webview on the provider origin), produce an outcome.
    func fetch(_ service: UsageService) async -> UsageFetchOutcome
}

struct ProviderConfig {
    let provider: Provider
    let displayName: String
    /// Base page loaded for same-origin fetch (web-login providers only).
    let loginURL: URL
    /// Page shown in the login sheet (where the user actually signs in).
    let loginPageURL: URL
    /// Title for the login sheet ("Log in to …").
    let loginName: String
    /// True for web-login providers (Claude); false for token-paste providers (Codex).
    let usesWebView: Bool
    let defaultAccentHex: String
    let strategy: ProviderFetchStrategy

    static let claude = ProviderConfig(
        provider: .claude,
        displayName: "Claude",
        loginURL: URL(string: ClaudeAPI.base + "/")!,
        loginPageURL: URL(string: ClaudeAPI.loginURL)!,
        loginName: "Claude",
        usesWebView: true,
        defaultAccentHex: "#FF9500",
        strategy: ClaudeFetchStrategy())

    static let codex = ProviderConfig(
        provider: .codex,
        displayName: "Codex",
        loginURL: URL(string: ChatGPTAPI.loginURL)!,
        loginPageURL: URL(string: ChatGPTAPI.loginURL)!,
        loginName: "Codex",
        usesWebView: false,
        defaultAccentHex: "#30D158",
        strategy: CodexFetchStrategy())
}
