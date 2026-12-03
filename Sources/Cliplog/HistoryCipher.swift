import CryptoKit
import Foundation
import Security

struct HistoryCipher {
    static let header = Data("CLIPLOG-HISTORY-1\n".utf8)
    var service = "local.clipboardhistory.mac.history"

    func seal(_ data: Data) throws -> Data {
        let key = try loadKey(createIfMissing: true)
        let box = try AES.GCM.seal(data, using: key, authenticating: Self.header)
        guard let combined = box.combined else { throw CipherError.invalidData }
        return Self.header + combined
    }

    func open(_ data: Data) throws -> Data {
        let key = try loadKey(createIfMissing: false)
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.header.count))
        return try AES.GCM.open(box, using: key, authenticating: Self.header)
    }

    private func loadKey(createIfMissing: Bool) throws -> SymmetricKey {
        // The macOS login keychain supports locally ad hoc signed builds.
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "history-encryption-key"
        ]
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            guard let bytes = result as? Data, bytes.count == 32 else { throw CipherError.invalidData }
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound, createIfMissing else { throw CipherError.keychain(status) }

        let key = SymmetricKey(size: .bits256)
        var attributes = identity
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        attributes[kSecAttrLabel as String] = "cliplog history encryption key"
        let added = SecItemAdd(attributes as CFDictionary, nil)
        if added == errSecDuplicateItem { return try loadKey(createIfMissing: false) }
        guard added == errSecSuccess else { throw CipherError.keychain(added) }
        return key
    }

    private enum CipherError: Error {
        case invalidData
        case keychain(OSStatus)
    }
}
