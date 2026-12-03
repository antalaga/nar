import Foundation
import Security

/// API keys for AI services live in the login Keychain, never in the settings file.
public enum AIKeychain {
    static let service="Nar AI connection"
    private static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false]
    }
    public static func key(for account:String) -> String? {
        var query=query(account)
        query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&item) == errSecSuccess,let data=item as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    public static func save(_ key:String,for account:String) throws {
        let query=query(account)
        let attributes:[String:Any]=[kSecValueData as String:Data(key.utf8),kSecAttrLabel as String:"Nar AI · \(account)"]
        var status=SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item=query;attributes.forEach { item[$0.key]=$0.value }
            status=SecItemAdd(item as CFDictionary,nil)
        }
        guard status == errSecSuccess else { throw AIError.server("Nar could not save the key in the Keychain (error \(status)).") }
    }
    public static func remove(for account:String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
