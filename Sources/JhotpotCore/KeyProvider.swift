import CryptoKit
import Foundation
import Security

public enum KeyProviderError: Error, Equatable {
    case keychain(OSStatus)
    case invalidKeyData
}

/// Supplies the 256-bit key that encrypts the history.
public protocol KeyProvider: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
}

/// Stores the history key in the macOS Keychain.
///
/// The key is generated once with CryptoKit, saved as a generic password that is only accessible while
/// the Mac is unlocked and never synced or migrated to another device
/// (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, `kSecAttrSynchronizable = false`).
public struct KeychainKeyProvider: KeyProvider {
    public let service: String
    public let account: String

    public init(service: String = "dev.jhotpot.Jhotpot", account: String = "history-encryption-key") {
        self.service = service
        self.account = account
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        if let existing = try readKey() { return existing }
        let key = SymmetricKey(size: .bits256)
        try store(key)
        return key
    }

    /// The key if one is stored, without creating one. Used to move a key saved under an earlier name.
    public func existingKey() throws -> SymmetricKey? { try readKey() }

    /// Saves `key`, replacing any key already stored under this service and account.
    public func replaceKey(with key: SymmetricKey) throws {
        try deleteKey()
        try store(key)
    }

    /// Deletes the key. All existing history becomes unreadable (used by "reset all data").
    public func deleteKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeyProviderError.keychain(status) }
    }

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any,
        ]
    }

    private func readKey() throws -> SymmetricKey? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, data.count == 32 else { throw KeyProviderError.invalidKeyData }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            return nil
        default:
            throw KeyProviderError.keychain(status)
        }
    }

    private func store(_ key: SymmetricKey) throws {
        var attributes = baseQuery
        attributes[kSecValueData] = key.withUnsafeBytes { Data($0) }
        attributes[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attributes[kSecAttrLabel] = "Jhotpot history encryption key"
        attributes[kSecAttrDescription] = "Encrypts Jhotpot's local clipboard history"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeyProviderError.keychain(status) }
    }
}

/// A fixed in-memory key (tests).
public struct StaticKeyProvider: KeyProvider {
    private let keyData: Data
    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) {
        keyData = key.withUnsafeBytes { Data($0) }
    }
    public func loadOrCreateKey() throws -> SymmetricKey { SymmetricKey(data: keyData) }
}
