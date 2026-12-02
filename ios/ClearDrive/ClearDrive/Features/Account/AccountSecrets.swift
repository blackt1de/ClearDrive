//
//  AccountSecrets.swift
//  ClearDrive
//
//  What an account keeps in the Keychain. The session and Apple's id for this person stay on this
//  phone. The keys that lock backups are in iCloud Keychain, so the person's other phones have
//  them and ClearDrive never does.
//

import Foundation
import Security

protocol AccountSecrets: AnyObject {
    func read(_ item: SecretItem) throws -> Data?
    func write(_ data: Data, _ item: SecretItem) throws
    func remove(_ item: SecretItem) throws
    /// The backup keys there are, by id.
    func keys() throws -> [String: Data]
}

nonisolated enum SecretItem: Hashable, Sendable {
    case session, appleUser
    /// A backup key, by its id.
    case key(String)

    static let deviceService = "ClearDrive account", keyService = "ClearDrive backup key"

    var service: String { if case .key = self { Self.keyService } else { Self.deviceService } }
    var account: String {
        switch self {
        case .session: "session"
        case .appleUser: "apple-user"
        case .key(let id): id
        }
    }
    /// Goes to the person's other devices through iCloud Keychain.
    var syncs: Bool { if case .key = self { true } else { false } }
}

nonisolated enum KeychainProblem: Error, Equatable { case status(OSStatus) }

nonisolated enum KeychainQuery {
    static func find(_ item: SecretItem) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: item.service, kSecAttrAccount: item.account,
         kSecAttrSynchronizable: item.syncs, kSecUseDataProtectionKeychain: true]
    }

    static func contents(_ data: Data, _ item: SecretItem) -> [CFString: Any] {
        [kSecValueData: data,
         kSecAttrAccessible: item.syncs ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
    }

    static var everyKey: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: SecretItem.keyService, kSecAttrSynchronizable: true, kSecUseDataProtectionKeychain: true,
         kSecReturnAttributes: true, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitAll]
    }
}

final class KeychainSecrets: AccountSecrets {
    nonisolated deinit {}

    func read(_ item: SecretItem) throws -> Data? {
        var found: CFTypeRef?
        let query = KeychainQuery.find(item).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess: return found as? Data
        case errSecItemNotFound: return nil
        case let status: throw KeychainProblem.status(status)
        }
    }

    func write(_ data: Data, _ item: SecretItem) throws {
        let find = KeychainQuery.find(item), contents = KeychainQuery.contents(data, item)
        var status = SecItemUpdate(find as CFDictionary, contents as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(find.merging(contents) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw KeychainProblem.status(status) }
    }

    func remove(_ item: SecretItem) throws {
        let status = SecItemDelete(KeychainQuery.find(item) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainProblem.status(status) }
    }

    func keys() throws -> [String: Data] {
        var found: CFTypeRef?
        switch SecItemCopyMatching(KeychainQuery.everyKey as CFDictionary, &found) {
        case errSecSuccess:
            return ((found as? [[CFString: Any]]) ?? []).reduce(into: [:]) { out, item in
                if let id = item[kSecAttrAccount] as? String, let data = item[kSecValueData] as? Data { out[id] = data }
            }
        case errSecItemNotFound: return [:]
        case let status: throw KeychainProblem.status(status)
        }
    }
}
