import BeockKit
import Foundation
import Security

enum AIProvider: String, CaseIterable, Identifiable {
    case apple, claude

    var id: String { rawValue }

    var label: String {
        switch self {
        case .apple: "Apple Intelligence"
        case .claude: "Claude"
        }
    }
}

/// User settings. Secrets live in the Keychain; everything else in UserDefaults.
@Observable
final class AppSettings {
    static let defaultServerURL = "https://beock.umn.app"
    /// The server's first address. It still works, but anything saved with it moves to the new one.
    private static let oldServerURL = "https://beock.sho-253.workers.dev"

    static func movedToCurrentServer(_ url: String) -> String {
        guard url == oldServerURL || url.hasPrefix(oldServerURL + "/") else { return url }
        return defaultServerURL + url.dropFirst(oldServerURL.count)
    }

    private let defaults = UserDefaults.standard

    var serverURL: String {
        didSet { defaults.set(serverURL, forKey: "serverURL") }
    }

    var aiProvider: AIProvider {
        didSet { defaults.set(aiProvider.rawValue, forKey: "aiProvider") }
    }

    var claudeModel: String {
        didSet { defaults.set(claudeModel, forKey: "claudeModel") }
    }

    /// Account session token from the server. Also authorizes sync.
    var sessionToken: String {
        didSet { Keychain.set(sessionToken, for: "sessionToken") }
    }

    var claudeAPIKey: String {
        didSet { Keychain.set(claudeAPIKey, for: "claudeAPIKey") }
    }

    init() {
        let storedURL = defaults.string(forKey: "serverURL")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        serverURL = storedURL.isEmpty ? Self.defaultServerURL : Self.movedToCurrentServer(storedURL)
        aiProvider = AIProvider(rawValue: defaults.string(forKey: "aiProvider") ?? "") ?? .apple
        claudeModel = defaults.string(forKey: "claudeModel") ?? "claude-opus-5-5"
        sessionToken = Keychain.get("sessionToken") ?? ""
        claudeAPIKey = Keychain.get("claudeAPIKey") ?? ""
        // The manual sync token from before accounts is replaced by the session token.
        if Keychain.get("syncToken") != nil { Keychain.set("", for: "syncToken") }
    }

    /// Server base URL with a trailing slash, for relative API paths.
    var baseURL: URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed.hasSuffix("/") ? trimmed : trimmed + "/")
    }

    var syncConfig: SyncConfig? {
        guard let url = baseURL, !sessionToken.isEmpty else { return nil }
        return SyncConfig(baseURL: url, token: sessionToken)
    }
}

enum Keychain {
    private static let service = "app.beock"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, for account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
