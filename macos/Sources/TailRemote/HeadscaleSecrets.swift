// Headscale edition, 2026-12-26. Never put the pairing code or the CLI key in a preferences file.
import Foundation
import Security

enum HeadscaleSecrets {
    static let bundleID = "local.naban.TailRemoteHeadscale"
    static var production: Bool { Bundle.main.bundleIdentifier == bundleID }
    enum Entry: String { case sharing = "Direct Network", management = "Local control" }

    private static func query(_ entry: Entry) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: bundleID,
         kSecAttrAccount as String: entry.rawValue,
         kSecAttrSynchronizable as String: false]
    }
    private static func verify(_ code: OSStatus) throws {
        guard code == errSecSuccess else {
            throw PlatformError("钥匙串访问失败（\(code)），请解锁登录钥匙串并重试。", status: 500)
        }
    }
    static func data(_ entry: Entry) throws -> Data? {
        var q = query(entry)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let rc = SecItemCopyMatching(q as CFDictionary, &result)
        if rc == errSecItemNotFound { return nil }
        try verify(rc)
        guard let data = result as? Data else { throw PlatformError("无法读取钥匙串记录。",status:500) }
        return data
    }
    static func set(_ entry: Entry, _ bytes: Data, insertOnly: Bool = false) throws {
        var q = query(entry)
        let change = [kSecValueData as String: bytes]
        if !insertOnly {
            let rc = SecItemUpdate(q as CFDictionary, change as CFDictionary)
            if rc != errSecItemNotFound { try verify(rc); return }
        }
        q[kSecValueData as String] = bytes
        q[kSecAttrLabel as String] = "TailRemote · Headscale — " + entry.rawValue
        try verify(SecItemAdd(q as CFDictionary, nil))
    }
    static func removeManagementKey(ifMatching key: String?) {
        guard let current = try? data(.management) else {return}
        if let key, current != Data(key.utf8) {return}
        SecItemDelete(query(.management) as CFDictionary)
    }
    static func config() throws -> DirectNetworkConfig {
        guard let bytes = try data(.sharing) else { return DirectNetworkConfig() }
        guard let value = DirectNetworkConfig(dictionary: try JSONObject.decode(bytes)),
              DirectNetworkConfig.isValidPort(value.port), !value.enabled || !value.token.isEmpty else {
            throw PlatformError("无法读取直连配置。", status:500)
        }
        return value
    }
    static func save(_ value: DirectNetworkConfig, insertOnly: Bool = false) throws {
        try set(.sharing, JSONSerialization.data(withJSONObject: value.dictionary), insertOnly: insertOnly)
    }
    // The installer supplies an existing profile once via stdin. No dependency on its source.
    static func importProfile() throws {
        guard production, isatty(STDIN_FILENO) == 0,
              let bytes = try FileHandle.standardInput.read(upToCount:4096),
              let config = DirectNetworkConfig(dictionary:try JSONObject.decode(bytes)),
              config.port == 7444, config.enabled, DirectNetworkConfig.isShortToken(config.token) ||
              config.token.range(of:"^[A-Za-z0-9_-]{24,128}$",options:.regularExpression) != nil
        else { throw PlatformError("未导入无效配置。", status:400) }
        try save(config, insertOnly:true)
    }
}
