import Foundation
import Security

/// API keys for AI services, in a file in Nar's settings folder that only this user can read.
/// Not in the Keychain: Nar has no Apple team ID, so macOS asked for the Keychain password after every new build.
public enum AIKeyStore {
    /// Changed only by tests.
    nonisolated(unsafe) static var folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Nar",isDirectory:true)
    static var file:URL { folder.appendingPathComponent("AI Keys.json") }
    private static let lock=NSLock()

    public static func key(for account:String) -> String? {
        lock.lock();defer { lock.unlock() }
        if let key=read()[account] { return key }
        // A key saved by an earlier version moves out of the Keychain once.
        guard let key=LegacyKeychain.key(for:account) else { return nil }
        var keys=read();keys[account]=key
        if (try? write(keys)) != nil { LegacyKeychain.remove(for:account) }
        return key
    }

    public static func save(_ key:String,for account:String) throws {
        lock.lock();defer { lock.unlock() }
        var keys=read();keys[account]=key
        try write(keys)
    }

    public static func remove(for account:String) {
        lock.lock();defer { lock.unlock() }
        var keys=read();keys[account]=nil
        try? write(keys)
        LegacyKeychain.remove(for:account)
    }

    private static func read() -> [String:String] {
        guard let data=try? Data(contentsOf:file),let keys=try? JSONDecoder().decode([String:String].self,from:data) else { return [:] }
        return keys
    }

    /// Writes a new file with owner-only access, then puts it in place, so the keys are never readable by others.
    private static func write(_ keys:[String:String]) throws {
        let manager=FileManager.default
        try manager.createDirectory(at:folder,withIntermediateDirectories:true)
        let data=try JSONEncoder().encode(keys)
        let temporary=folder.appendingPathComponent(".AI Keys \(UUID().uuidString).json")
        guard manager.createFile(atPath:temporary.path,contents:data,attributes:[.posixPermissions:0o600]) else {
            throw AIError.server("Nar could not save the key.")
        }
        guard rename(temporary.path,file.path) == 0 else {
            try? manager.removeItem(at:temporary)
            throw AIError.server("Nar could not save the key.")
        }
    }
}

/// Where earlier versions kept the keys. Read once to move a key, then removed without asking.
enum LegacyKeychain {
    static let service="Nar AI connection"
    private static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecAttrSynchronizable as String:false]
    }
    static func key(for account:String) -> String? {
        var query=query(account)
        query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&item) == errSecSuccess,let data=item as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    static func remove(for account:String) {
        var query=query(account)
        query[kSecUseAuthenticationUI as String]=kSecUseAuthenticationUIFail
        SecItemDelete(query as CFDictionary)
    }
}
