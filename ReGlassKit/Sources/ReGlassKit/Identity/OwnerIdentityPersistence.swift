import Foundation
import Security

/// Reconciles two copies of the same opaque identity. Callers serialize access and validate the stored format.
/// No existing copy is replaced: an unreadable or conflicting copy stops the operation.
struct OwnerIdentityPersistence {
    enum Failure: Error, Equatable {
        case conflictingCopies
        case readbackFailed
    }

    let readLegacy: () throws -> Data?
    let readDurable: () throws -> Data?
    let addDurable: (Data) throws -> Void
    let writeLegacyIfAbsent: (Data) throws -> Void
    let validate: (Data) throws -> Void

    func load() throws -> Data? {
        let legacy = try readLegacy()
        let durable = try readDurable()
        if let legacy { try validate(legacy) }
        if let durable { try validate(durable) }

        switch (legacy, durable) {
        case (nil, nil):
            return nil
        case (.some(let legacy), .some(let durable)):
            guard legacy == durable else { throw Failure.conflictingCopies }
            return legacy
        case (.some(let legacy), nil):
            try addAndReadBackDurable(legacy)
            return try readBackBoth(legacy)
        case (nil, .some(let durable)):
            try writeLegacyIfAbsent(durable)
            return try readBackBoth(durable)
        }
    }

    /// Only the explicit transfer path supplies generation. A partially completed save is reused on retry.
    func creatingIfNeeded(generate: () throws -> Data) throws -> (data: Data, reused: Bool) {
        if let stored = try load() { return (stored, true) }
        let fresh = try generate()
        try validate(fresh)
        // Save the device-only copy first, so a failed legacy write can restore it on the next attempt.
        try addAndReadBackDurable(fresh)
        try writeLegacyIfAbsent(fresh)
        return (try readBackBoth(fresh), false)
    }

    private func addAndReadBackDurable(_ expected: Data) throws {
        try addDurable(expected)
        guard let stored = try readDurable() else { throw Failure.readbackFailed }
        try validate(stored)
        guard stored == expected else { throw Failure.conflictingCopies }
    }

    private func readBackBoth(_ expected: Data) throws -> Data {
        guard let legacy = try readLegacy(), let durable = try readDurable() else {
            throw Failure.readbackFailed
        }
        try validate(legacy)
        try validate(durable)
        guard legacy == expected, durable == expected else { throw Failure.conflictingCopies }
        return legacy
    }
}

/// A second, direct owner-identity copy, distinct from Vault's wrapping key. It has no update/delete path,
/// synchronization or access group. Keychain survival after app deletion is not an iOS persistence guarantee.
enum OwnerIdentityKeychainStore {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "reglass.owner-identity",
            kSecAttrAccount as String: "owner-identity-pem-v1",
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    static func read() throws -> Data? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ReGlassError.keyUnavailable }
        guard let data = result as? Data else {
            throw ReGlassError.protocolFailure("the durable owner identity is unreadable")
        }
        return data
    }

    static func add(_ data: Data) throws {
        var attributes = query
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard let existing = try read() else { throw OwnerIdentityPersistence.Failure.readbackFailed }
            guard existing == data else { throw OwnerIdentityPersistence.Failure.conflictingCopies }
            return
        }
        guard status == errSecSuccess else { throw ReGlassError.keyUnavailable }
    }
}
