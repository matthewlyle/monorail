import Foundation
import Security

/// What the app needs to reach Plex again. It only ever lives in the Keychain.
nonisolated struct Account: Codable, Sendable {
    var token: String
    /// The server and music library in use. Earlier builds could save the wrong one, under another name.
    var library: Server?

    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.matthewlyle.tinytunes", kSecAttrAccount: "plex"] }

    private static func item(_ d: Data) -> [CFString: Any] {
        #if os(iOS)
        // Music has to carry on while the phone is locked, so the account must be readable then.
        [kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        #else
        [kSecValueData: d]
        #endif
    }

    static func load() -> Account? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(Account.self, from: d)
    }

    func save() {
        guard let d = try? JSONEncoder().encode(self) else { return }
        let new = Self.item(d)
        if SecItemUpdate(Self.query as CFDictionary, new as CFDictionary) == errSecItemNotFound {
            SecItemAdd(Self.query.merging(new) { $1 } as CFDictionary, nil)
        }
    }

    static func forget() { SecItemDelete(query as CFDictionary) }
}
