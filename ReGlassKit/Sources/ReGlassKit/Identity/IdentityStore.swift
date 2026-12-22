import Foundation

/// What ReGlass knows about one pair of glasses it set up. The owner key is stored once, separately; a record only
/// says which glasses it belongs to and how far setup got.
struct IdentityRecord: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Identity is known and the ownership exchange is pending. Saved before svc36 message 0x2002.
        case pending
        /// Ownership transferred; the trusted reconnect hasn't confirmed it yet.
        case unverified
        /// Confirmed by a trusted reconnect: trust both ways, READY, matching serial, measured battery.
        case verified
        /// The glasses turned the key down (set up with another app since).
        case refused
    }

    /// The CBPeripheral identifier the glasses were last verified under.
    var glassesID: UUID
    var serial: String
    var state: State
    var createdAt: Date
}

/// ReGlass's owner identity: matching sealed-file and device-only Keychain copies, plus the glasses records.
///
/// Rules this type enforces:
/// - There is at most one owner key. It is created only when neither copy exists and both copies are read back
///   before use. Neither an unreadable copy nor a conflict is a reason to generate or replace an identity.
/// - Records are replaced whole, by serial, in one atomic write.
///
/// Every operation runs under one process-wide lock, so read-modify-write sequences don't interleave.
enum IdentityStore {
    private static let vault = Vault(purpose: "owner-identity")
    private static let lock = NSRecursiveLock()

    private static var directory: URL {
        get throws { try ReGlassKitStorage.directory.appendingPathComponent("identity", isDirectory: true) }
    }
    private static var keyFile: URL { get throws { try directory.appendingPathComponent("owner-key.sealed") } }
    private static var recordsFile: URL { get throws { try directory.appendingPathComponent("glasses.sealed") } }

    // MARK: Owner key

    /// The stored owner key, or nil when neither copy exists. Validates, migrates or restores matching copies.
    /// This cannot recover an identity lost before the second copy was stored.
    static func ownerKey() throws -> OwnerKey? {
        try lock.withLock {
            guard let pem = try ownerPersistence().load() else { return nil }
            return try OwnerKey.load(pem: pem.byteArray)
        }
    }

    /// The stored owner key, or a new one saved in both stores and read back before it is returned.
    /// Called only by an explicit transfer. `reused` says which; existing copies are never replaced.
    static func ownerKeyCreatingIfNeeded() throws -> (key: OwnerKey, reused: Bool) {
        try lock.withLock {
            let result = try ownerPersistence().creatingIfNeeded { Data(OwnerKey.generate().pem) }
            let stored = try OwnerKey.load(pem: result.data.byteArray)
            if !result.reused { kitLog("ownership", "new owner key saved and read back on this iPhone") }
            return (stored, result.reused)
        }
    }

    /// All repository operations run under the existing IdentityStore lock, including migration/readback.
    private static func ownerPersistence() throws -> OwnerIdentityPersistence {
        let file = try keyFile
        return OwnerIdentityPersistence(readLegacy: {
            try read(file).map { Data($0) }
        }, readDurable: {
            try OwnerIdentityKeychainStore.read()
        }, addDurable: { bytes in
            try OwnerIdentityKeychainStore.add(bytes)
        }, writeLegacyIfAbsent: { bytes in
            if let existing = try read(file) {
                guard Data(existing) == bytes else { throw OwnerIdentityPersistence.Failure.conflictingCopies }
                return
            }
            try write(bytes.byteArray, to: file)
        }, validate: { bytes in
            _ = try OwnerKey.load(pem: bytes.byteArray)
        })
    }

    // MARK: Records

    static func records() throws -> [IdentityRecord] {
        try lock.withLock {
            guard let bytes = try read(try recordsFile) else { return [] }
            do {
                return try JSONDecoder().decode([IdentityRecord].self, from: Data(bytes))
            } catch {
                throw ReGlassError.protocolFailure("the saved glasses list is damaged")
            }
        }
    }

    static func record(serial: String) throws -> IdentityRecord? {
        try records().first { $0.serial == serial }
    }

    /// Saves `record`, replacing any record with the same serial.
    static func save(_ record: IdentityRecord) throws {
        try lock.withLock {
            var all = try records().filter { $0.serial != record.serial }
            all.append(record)
            try write(try JSONEncoder().encode(all).byteArray, to: try recordsFile)
        }
    }

    /// Changes the state of the record for `serial`, if there is one.
    static func setState(_ state: IdentityRecord.State, serial: String) throws {
        try lock.withLock {
            guard var record = try record(serial: serial), record.state != state else { return }
            record.state = state
            try save(record)
        }
    }

    /// Drops the record for `serial`. The owner key stays.
    static func remove(serial: String) throws {
        try lock.withLock {
            let remaining = try records().filter { $0.serial != serial }
            try write(try JSONEncoder().encode(remaining).byteArray, to: try recordsFile)
        }
    }

    // MARK: Files

    private static func read(_ url: URL) throws -> [UInt8]? {
        do {
            return try vault.read(url)
        } catch Vault.Failure.keyUnavailable {
            throw ReGlassError.keyUnavailable
        } catch Vault.Failure.unreadable {
            throw ReGlassError.protocolFailure("a saved identity file is damaged")
        }
    }

    private static func write(_ bytes: [UInt8], to url: URL) throws {
        do {
            try vault.write(bytes, to: url)
        } catch Vault.Failure.keyUnavailable {
            throw ReGlassError.keyUnavailable
        }
    }
}
