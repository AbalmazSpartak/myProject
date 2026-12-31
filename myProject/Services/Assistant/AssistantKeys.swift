import Foundation
import Security

/// Ключи сервисов ИИ — в связке ключей iPhone и только на этом телефоне: ни в резервную копию приложения,
/// ни в iCloud они не попадают. Запись есть — читатель подключил сервис (у домашнего компьютера ключ бывает пустым)
nonisolated enum AssistantKeys {
    private static let keychainService = "assistant-keys"

    static func key(_ service: AssistantService) -> String? {
        var query = base(service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text == noKey ? "" : text
    }

    static func isConnected(_ service: AssistantService) -> Bool { key(service) != nil }

    /// nil — отключить
    @discardableResult
    static func set(_ key: String?, for service: AssistantService) -> Bool {
        SecItemDelete(base(service) as CFDictionary)
        guard let key else { return true }
        var item = base(service)
        item[kSecValueData as String] = Data((key.isEmpty ? noKey : key).utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// «sk-••••3f9a»: узнать свой ключ, не показывая его
    static func masked(_ key: String) -> String {
        guard key.count > 12 else { return key.isEmpty ? "" : "••••••••" }
        return key.prefix(3) + "••••••••" + key.suffix(4)
    }

    /// Подключено без ключа: пустую запись связка ключей хранит не везде одинаково
    private static let noKey = "-"

    private static func base(_ service: AssistantService) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: service.rawValue]
    }
}
