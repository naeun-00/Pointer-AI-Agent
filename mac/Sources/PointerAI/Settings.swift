#if canImport(AppKit)
import Foundation
import PointerCore
import Security

/// User settings. The access token goes to the Keychain; everything else to UserDefaults.
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "enabled") } }
    @Published var serverURL: String { didSet { d.set(serverURL, forKey: "serverURL") } }
    @Published var excludedApps: [String] { didSet { d.set(excludedApps, forKey: "excludedApps") } }
    @Published var token: String { didSet { Keychain.set(token, account: "clientToken") } }

    private init() {
        enabled = d.bool(forKey: "enabled")
        serverURL = d.string(forKey: "serverURL") ?? "http://localhost:8787"
        excludedApps = d.stringArray(forKey: "excludedApps") ?? Privacy.defaultExcludedApps
        token = Keychain.get(account: "clientToken") ?? ""
    }

    var client: PointerClient? {
        guard let url = URL(string: serverURL), !token.isEmpty else { return nil }
        return PointerClient(serverURL: url, token: token)
    }

    func isExcluded(bundleId: String?) -> Bool {
        guard let b = bundleId else { return true }
        return b == Bundle.main.bundleIdentifier || excludedApps.contains(b)
    }
}

enum Keychain {
    private static let service = "ai.pointer.mac"

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func get(account: String) -> String? {
        var q = base(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, account: String) {
        SecItemDelete(base(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
#endif
