import Foundation

public enum ClaudeAPI {
    public static let base = "https://claude.ai"
    public static let loginURL = base + "/login"
    public static let orgsPath = "/api/organizations"
    public static func usagePath(org: String) -> String { "/api/organizations/\(org)/usage" }
}

public enum ChatGPTAPI {
    public static let base = "https://chatgpt.com"
    public static let sessionPath = "/api/auth/session"
    public static let usagePath = "/backend-api/wham/usage"
    public static let usagePageURL = base + "/codex/cloud/settings/analytics#usage"
    public static let loginURL = base + "/"
}

public enum AppConfig {
    public static let appGroupID = "group.com.stanleyswiss.claudeusage"
    public static let bgRefreshTaskID = "com.stanleyswiss.claudeusage.refresh"
    public static let widgetKind = "ClaudeUsageWidget"
    public static let deepLinkURL = "claudeusage://refresh"
}
