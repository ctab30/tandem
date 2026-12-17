import Foundation
import Security

public enum OpenRouterKeyLocation: String, Sendable {
    case saved
    case systemKeychain
    case missing
}

/// OpenRouter key for Tandem.
/// Own item: generic password service `com.ctab.tandem`, account `openrouter_api_key`.
/// If that item is absent, the existing generic-password service `openrouter-api-key` is used.
/// The key value is never logged.
public enum KeychainStore {
    public static let service = "com.ctab.tandem"
    private static let account = "openrouter_api_key"
    public static let fallbackService = "openrouter-api-key"

    private final class CacheBox: @unchecked Sendable {
        var value: String?
        var loaded = false
        let lock = NSLock()
    }

    private static let cache = CacheBox()

    public static func loadOpenRouterKey() -> String? {
        if let own = loadOwn() { return own }
        return readPassword(service: fallbackService, account: nil)
    }

    public static func hasOpenRouterKey() -> Bool {
        exists(service: service, account: account) || exists(service: fallbackService, account: nil)
    }

    public static func location() -> OpenRouterKeyLocation {
        if exists(service: service, account: account) { return .saved }
        if exists(service: fallbackService, account: nil) { return .systemKeychain }
        return .missing
    }

    @discardableResult
    public static func saveOpenRouterKey(_ key: String) -> OSStatus {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return errSecParam }
        _ = deleteOwn()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecSuccess {
            cache.lock.lock()
            cache.value = trimmed
            cache.loaded = true
            cache.lock.unlock()
        }
        return status
    }

    @discardableResult
    public static func deleteOpenRouterKey() -> OSStatus {
        let status = deleteOwn()
        cache.lock.lock()
        cache.value = nil
        cache.loaded = true
        cache.lock.unlock()
        return status
    }

    public static func describeError(_ status: OSStatus) -> String {
        switch status {
        case errSecSuccess:
            return "Saved"
        case errSecAuthFailed:
            return "Keychain denied access"
        case errSecUserCanceled:
            return "Keychain prompt canceled"
        case errSecDuplicateItem:
            return "Duplicate Keychain entry"
        case errSecInteractionNotAllowed:
            return "Keychain is locked or interaction is not allowed"
        default:
            return "Keychain error \(status)"
        }
    }

    private static func loadOwn() -> String? {
        cache.lock.lock()
        if cache.loaded {
            let value = cache.value
            cache.lock.unlock()
            return value
        }
        cache.lock.unlock()
        let value = readPassword(service: service, account: account)
        cache.lock.lock()
        cache.value = value
        cache.loaded = true
        cache.lock.unlock()
        return value
    }

    private static func exists(service: String, account: String?) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: false
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    private static func readPassword(service: String, account: String?) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecReturnData as String: true
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    private static func deleteOwn() -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecItemNotFound ? errSecSuccess : status
    }
}
