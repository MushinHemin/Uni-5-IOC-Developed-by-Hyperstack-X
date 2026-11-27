import Foundation
import Security

public enum KeychainPasswords {
    private static func query(server: ServerAddress, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.hyperstackx.uni.native.login:" + server.origin,
            kSecAttrAccount as String: account
        ]
    }

    public static func load(server: ServerAddress, account: String) throws -> String? {
        var attributes = query(server: server, account: account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    public static func save(_ password: String, server: ServerAddress, account: String) throws {
        let key = query(server: server, account: account)
        let value = [kSecValueData as String: Data(password.utf8)]
        let status = SecItemAdd(key.merging(value) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(key as CFDictionary, value as CFDictionary))
        } else {
            try check(status)
        }
    }

    public static func remove(server: ServerAddress, account: String) throws {
        let status = SecItemDelete(query(server: server, account: account) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
