import Foundation
import Security

/// The key your computers use. Made on first use and kept in the Keychain, on this phone only.
enum Key {
    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "relay.key", kSecAttrAccount: "api"] }

    static func load() -> String {
        var result: CFTypeRef?
        if SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8), key.count >= 24 { return key }
        return replace()
    }

    /// Makes a new key. The old one stops working.
    @discardableResult static func replace() -> String {
        let key = randomCode(28)
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        return key
    }
}
