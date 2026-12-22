import Foundation
@testable import ReGlassKit
import XCTest

/// Opaque synthetic bytes and injected repositories only: no real identities, Keychain, files or devices.
final class OwnerIdentityPersistenceTests: XCTestCase {
    func testNeitherCopyReturnsNilWithoutCreatingOrWriting() throws {
        let repository = IdentityRepository()
        XCTAssertNil(try repository.persistence.load())
        XCTAssertEqual(repository.adds, 0)
        XCTAssertEqual(repository.writes, 0)
        XCTAssertEqual(repository.generations, 0)
    }

    func testLegacyCopyMigratesAndReadsBackWithoutChangingIt() throws {
        let repository = IdentityRepository(legacy: IdentityRepository.first)
        let result = try repository.create()
        XCTAssertTrue(result.reused)
        XCTAssertEqual(result.data, IdentityRepository.first)
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        XCTAssertEqual(repository.adds, 1)
        XCTAssertEqual(repository.writes, 0)
        XCTAssertEqual(repository.generations, 0)
    }

    func testDurableCopyRestoresLegacyWithoutCreatingAnotherIdentity() throws {
        let repository = IdentityRepository(durable: IdentityRepository.first)
        let result = try repository.create()
        XCTAssertTrue(result.reused)
        XCTAssertEqual(result.data, IdentityRepository.first)
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        XCTAssertEqual(repository.adds, 0)
        XCTAssertEqual(repository.writes, 1)
        XCTAssertEqual(repository.generations, 0)
    }

    func testMatchingCopiesAreReadWithoutWritesOrGeneration() throws {
        let repository = IdentityRepository(legacy: IdentityRepository.first, durable: IdentityRepository.first)
        XCTAssertEqual(try repository.create().data, IdentityRepository.first)
        XCTAssertEqual(repository.adds, 0)
        XCTAssertEqual(repository.writes, 0)
        XCTAssertEqual(repository.generations, 0)
    }

    func testConflictingCopiesFailWithoutReplacementOrGeneration() {
        let repository = IdentityRepository(legacy: IdentityRepository.first, durable: IdentityRepository.second)
        XCTAssertThrowsError(try repository.create()) {
            XCTAssertEqual($0 as? OwnerIdentityPersistence.Failure, .conflictingCopies)
        }
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.durable, IdentityRepository.second)
        XCTAssertEqual(repository.adds, 0)
        XCTAssertEqual(repository.writes, 0)
        XCTAssertEqual(repository.generations, 0)
    }

    func testCorruptCopyIsNotReplacedByTheOtherValidCopy() {
        for corruptLegacy in [true, false] {
            let repository = IdentityRepository(
                legacy: corruptLegacy ? IdentityRepository.corrupt : IdentityRepository.first,
                durable: corruptLegacy ? IdentityRepository.first : IdentityRepository.corrupt)
            XCTAssertThrowsError(try repository.create()) {
                XCTAssertEqual($0 as? RepositoryFailure, .corrupt)
            }
            XCTAssertEqual(repository.adds, 0)
            XCTAssertEqual(repository.writes, 0)
            XCTAssertEqual(repository.generations, 0)
        }
    }

    func testReadDenialNeverCreatesOrRestoresAnIdentity() {
        for denyLegacy in [true, false] {
            let repository = IdentityRepository()
            if denyLegacy { repository.legacyReadError = .denied }
            else { repository.durableReadError = .denied }
            XCTAssertThrowsError(try repository.create()) {
                XCTAssertEqual($0 as? RepositoryFailure, .denied)
            }
            XCTAssertEqual(repository.adds, 0)
            XCTAssertEqual(repository.writes, 0)
            XCTAssertEqual(repository.generations, 0)
        }
    }

    func testFailedMigrationCanRetryTheSameLegacyIdentity() throws {
        let repository = IdentityRepository(legacy: IdentityRepository.first)
        repository.addError = .writeFailed
        XCTAssertThrowsError(try repository.create())
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertNil(repository.durable)
        repository.addError = nil
        XCTAssertEqual(try repository.create().data, IdentityRepository.first)
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        XCTAssertEqual(repository.generations, 0)
    }

    func testFailedRestoreCanRetryWithoutChangingDurableIdentity() throws {
        let repository = IdentityRepository(durable: IdentityRepository.first)
        repository.writeError = .writeFailed
        XCTAssertThrowsError(try repository.create())
        XCTAssertNil(repository.legacy)
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        repository.writeError = nil
        XCTAssertEqual(try repository.create().data, IdentityRepository.first)
        XCTAssertEqual(repository.generations, 0)
    }

    func testExplicitCreationStoresAndReadsBackBothCopies() throws {
        let repository = IdentityRepository()
        let result = try repository.create()
        XCTAssertFalse(result.reused)
        XCTAssertEqual(result.data, IdentityRepository.first)
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        XCTAssertEqual(repository.generations, 1)
        XCTAssertTrue(try repository.create().reused)
        XCTAssertEqual(repository.generations, 1)
    }

    func testCreationWriteFailureRetainsDurableCopyForRetry() throws {
        let repository = IdentityRepository()
        repository.writeError = .writeFailed
        XCTAssertThrowsError(try repository.create())
        XCTAssertEqual(repository.durable, IdentityRepository.first)
        XCTAssertNil(repository.legacy)
        XCTAssertEqual(repository.generations, 1)
        repository.writeError = nil
        XCTAssertTrue(try repository.create().reused)
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.generations, 1)
    }

    func testDurableReadbackMissingConflictingOrDeniedCannotReachLegacyWrite() {
        for mode in 0..<3 {
            let repository = IdentityRepository()
            repository.afterAdd = { store in
                switch mode {
                case 0: store.durable = nil
                case 1: store.durable = IdentityRepository.second
                default: store.durableReadError = .denied
                }
            }
            XCTAssertThrowsError(try repository.create())
            XCTAssertNil(repository.legacy)
            XCTAssertEqual(repository.writes, 0)
            XCTAssertEqual(repository.generations, 1)
        }
    }

    func testLegacyReadbackMissingConflictingOrDeniedCannotReturnSuccess() {
        for mode in 0..<3 {
            let repository = IdentityRepository(durable: IdentityRepository.first)
            repository.afterWrite = { store in
                switch mode {
                case 0: store.legacy = nil
                case 1: store.legacy = IdentityRepository.second
                default: store.legacyReadError = .denied
                }
            }
            XCTAssertThrowsError(try repository.create())
            XCTAssertEqual(repository.durable, IdentityRepository.first)
            XCTAssertEqual(repository.generations, 0)
        }
    }

    func testRacingDifferentDurableAddFailsWithoutChangingLegacyCopy() {
        let repository = IdentityRepository(legacy: IdentityRepository.first)
        repository.afterAdd = { $0.durable = IdentityRepository.second }
        XCTAssertThrowsError(try repository.create()) {
            XCTAssertEqual($0 as? OwnerIdentityPersistence.Failure, .conflictingCopies)
        }
        XCTAssertEqual(repository.legacy, IdentityRepository.first)
        XCTAssertEqual(repository.writes, 0)
        XCTAssertEqual(repository.generations, 0)
    }
}

private enum RepositoryFailure: Error, Equatable { case denied, corrupt, writeFailed }

private final class IdentityRepository {
    // These are deliberately not a key format; the injected validator recognizes only fixture identifiers.
    static let first = Data([0x10, 0x20, 0x30])
    static let second = Data([0x40, 0x50, 0x60])
    static let corrupt = Data([0xFF])
    var legacy: Data?
    var durable: Data?
    var legacyReadError: RepositoryFailure?
    var durableReadError: RepositoryFailure?
    var addError: RepositoryFailure?
    var writeError: RepositoryFailure?
    var afterAdd: ((IdentityRepository) -> Void)?
    var afterWrite: ((IdentityRepository) -> Void)?
    var adds = 0
    var writes = 0
    var generations = 0

    init(legacy: Data? = nil, durable: Data? = nil) {
        self.legacy = legacy
        self.durable = durable
    }

    var persistence: OwnerIdentityPersistence {
        OwnerIdentityPersistence(readLegacy: {
            if let error = self.legacyReadError { throw error }
            return self.legacy
        }, readDurable: {
            if let error = self.durableReadError { throw error }
            return self.durable
        }, addDurable: { bytes in
            self.adds += 1
            if let error = self.addError { throw error }
            if self.durable == nil { self.durable = bytes }
            self.afterAdd?(self)
        }, writeLegacyIfAbsent: { bytes in
            self.writes += 1
            if let error = self.writeError { throw error }
            if let existing = self.legacy, existing != bytes {
                throw OwnerIdentityPersistence.Failure.conflictingCopies
            }
            if self.legacy == nil { self.legacy = bytes }
            self.afterWrite?(self)
        }, validate: { bytes in
            guard bytes == Self.first || bytes == Self.second else { throw RepositoryFailure.corrupt }
        })
    }

    func create() throws -> (data: Data, reused: Bool) {
        try persistence.creatingIfNeeded {
            self.generations += 1
            return Self.first
        }
    }
}
