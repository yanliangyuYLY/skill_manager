// Created by a

import Foundation
import Security

enum SecretStoreError: Error, Equatable, LocalizedError, Sendable {
    case keychainFailure(status: Int32)

    var errorDescription: String? {
        switch self {
        case .keychainFailure(let status):
            return "钥匙串操作失败（\(status)）"
        }
    }
}

protocol SecretStoreProtocol: Sendable {
    func readSecret(account: String) throws -> String?
    
    func saveSecret(_ value: String, account: String) throws
    func deleteSecret(account: String) throws
}

struct KeychainSecretStore: SecretStoreProtocol {
    let service: String

    init(service: String = "com.a.SkillManager.ai-summary") {
        self.service = service
    }

    func readSecret(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status: status)
        }
        guard let data = item as? Data else {
            throw SecretStoreError.keychainFailure(status: errSecDecode)
        }
        return String(data: data, encoding: .utf8)
    }

    func saveSecret(_ value: String, account: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteSecret(account: account)
            return
        }
        let data = Data(trimmed.utf8)
        let query = baseQuery(account: account)
        let updateStatus = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status: updateStatus)
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SecretStoreError.keychainFailure(status: addStatus)
        }
    }

    func deleteSecret(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)

        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw SecretStoreError.keychainFailure(status: status)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

final class InMemorySecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var secrets: [String: String] = [:]

    func readSecret(account: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return secrets[account]
    }

    func saveSecret(_ value: String, account: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        if trimmed.isEmpty {
            secrets.removeValue(forKey: account)
        } else {
            secrets[account] = trimmed
        }
    }

    func deleteSecret(account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        secrets.removeValue(forKey: account)
    }
}
