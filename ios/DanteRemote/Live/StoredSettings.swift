import DanteRemoteKit
import Foundation
import Security

/// The Mac's address and the last TV in UserDefaults; the remote key in the Keychain, on this iPhone only.
final class StoredSettings: RemoteSettings {
    private let defaults = UserDefaults.standard

    var address: String {
        get { defaults.string(forKey: "address") ?? "" }
        set { defaults.set(newValue, forKey: "address") }
    }

    var lastTarget: Target.ID? {
        get { defaults.string(forKey: "lastTarget") }
        set { defaults.set(newValue, forKey: "lastTarget") }
    }

    var key: String {
        get { Keychain.read() ?? "" }
        set { Keychain.write(newValue) }
    }
}

private enum Keychain {
    static let base: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.4thedoctor.dante.remote",
        kSecAttrAccount as String: "remote-key",
    ]

    static func read() -> String? {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String) {
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
