import Foundation
import Security

enum KeychainService {
    private static let service = "com.scrolla.reader.credentials"
    private static let azureKeyAccount = "azure_speech_api_key"
    private static let edgeKeyAccount = "edge_tts_api_key"
    private static let aiFilterKeyAccount = "ai_filter_api_key"
    private static let webdavPasswordAccount = "webdav_password"

    private static let cacheLock = NSLock()
    private nonisolated(unsafe) static var memoryCache: [String: String?] = [:]

    static func saveAzureKey(_ key: String) { save(key, account: azureKeyAccount) }
    static func loadAzureKey() -> String? { load(account: azureKeyAccount) }
    static func deleteAzureKey() { delete(account: azureKeyAccount) }

    static func saveEdgeTTSKey(_ key: String) { save(key, account: edgeKeyAccount) }
    static func loadEdgeTTSKey() -> String? { load(account: edgeKeyAccount) }

    static func saveAIFilterKey(_ key: String) { save(key, account: aiFilterKeyAccount) }
    static func loadAIFilterKey() -> String? { load(account: aiFilterKeyAccount) }

    static func saveWebDAVPassword(_ password: String) { save(password, account: webdavPasswordAccount) }
    static func loadWebDAVPassword() -> String? { load(account: webdavPasswordAccount) }

    private static func save(_ value: String, account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            delete(account: account)
            return
        }
        guard let data = trimmed.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(addQuery as CFDictionary, nil)

        cacheLock.lock()
        memoryCache[account] = trimmed
        cacheLock.unlock()
    }

    private static func load(account: String) -> String? {
        cacheLock.lock()
        if let cached = memoryCache[account] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        let loaded: String?
        if status == errSecSuccess,
           let data = result as? Data,
           let key = String(data: data, encoding: .utf8) {
            loaded = key
        } else {
            loaded = nil
        }

        cacheLock.lock()
        memoryCache[account] = loaded
        cacheLock.unlock()
        return loaded
    }

    private static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)

        cacheLock.lock()
        memoryCache[account] = .some(nil)
        cacheLock.unlock()
    }
}
