import Foundation
import Security
import ClaudeUsageCore

/// Cookie header + UA (and Codex account id) harvested from the logged-in
/// webview, replayed by the background URLSession fetch. Sensitive — Keychain
/// only, never UserDefaults, never logged.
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
