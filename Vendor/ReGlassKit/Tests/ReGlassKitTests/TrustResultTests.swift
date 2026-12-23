import Foundation
@testable import ReGlassKit
import XCTest

/// Pure status handling only: no owner keys, signatures, network, transport or device access.
final class TrustResultTests: XCTestCase {
    func testExplicitAppIdentityRefusalFinishesWithoutPeerOrCanary() {
        let result = TrustResult(txOk: false, rxOk: false, refusal: IdentityStatus.invalidAppIdentity)
        XCTAssertTrue(result.explicitlyRefused)
        XCTAssertTrue(result.exchangeFinished)
        XCTAssertTrue(result.keyRefused(canaryAnswered: false))
        XCTAssertFalse(result.complete)
    }

    func testExplicitSignatureRefusalFinishesWithoutPeerOrCanary() {
        let result = TrustResult(txOk: false, rxOk: false, refusal: IdentityStatus.invalidSignature)
        XCTAssertTrue(result.explicitlyRefused)
        XCTAssertTrue(result.exchangeFinished)
        XCTAssertTrue(result.keyRefused(canaryAnswered: false))
        XCTAssertFalse(result.complete)
    }

    func testExplicitRefusalThrowsBeforeLinkSetupContinuation() {
        for status in [IdentityStatus.invalidAppIdentity, IdentityStatus.invalidSignature] {
            let result = TrustResult(txOk: false, rxOk: false, refusal: status)
            var continued = false
            do {
                try result.checkExplicitRefusal()
                continued = true
                XCTFail("A known refusal must stop before EndLinkSetup")
            } catch {
                XCTAssertEqual(error as? ReGlassError, .keyRefused)
            }
            XCTAssertFalse(continued)
        }
    }

    func testAcceptanceWinsEvenWithAnEarlierRefusalStatus() throws {
        for status in [IdentityStatus.invalidAppIdentity, IdentityStatus.invalidSignature] {
            for peerReceived in [false, true] {
                let result = TrustResult(txOk: true, rxOk: peerReceived, refusal: status)
                XCTAssertFalse(result.explicitlyRefused)
                XCTAssertFalse(result.keyRefused(canaryAnswered: false))
                XCTAssertFalse(result.keyRefused(canaryAnswered: true))
                XCTAssertEqual(result.complete, peerReceived)
                XCTAssertEqual(result.exchangeFinished, peerReceived)
                try result.checkExplicitRefusal()
            }
        }
    }

    func testUnknownAndOtherStatusesDoNotBecomeExplicitRefusals() throws {
        let statuses: [Int?] = [nil, IdentityStatus.success, IdentityStatus.failure, IdentityStatus.notSupported,
                               IdentityStatus.unavailable, IdentityStatus.keyNotFound, IdentityStatus.invalidReceipt,
                               IdentityStatus.invalidNonce, IdentityStatus.invalidUserId, IdentityStatus.invalidTime,
                               0x0000, 0xFFFF]
        for status in statuses {
            let result = TrustResult(txOk: false, rxOk: false, refusal: status)
            XCTAssertFalse(result.explicitlyRefused)
            XCTAssertFalse(result.exchangeFinished)
            XCTAssertFalse(result.keyRefused(canaryAnswered: false))
            XCTAssertFalse(result.complete)
            try result.checkExplicitRefusal()
        }
    }

    func testMissingAcknowledgementRemainsInconclusive() throws {
        let result = TrustResult(txOk: false, rxOk: false)
        XCTAssertFalse(result.exchangeFinished)
        XCTAssertFalse(result.keyRefused(canaryAnswered: false))
        XCTAssertFalse(result.complete)
        try result.checkExplicitRefusal()
    }

    func testExistingPeerAndCanaryEvidenceRuleIsPreserved() throws {
        let peerOnly = TrustResult(txOk: false, rxOk: true)
        XCTAssertTrue(peerOnly.keyRefused(canaryAnswered: false))
        XCTAssertFalse(peerOnly.explicitlyRefused)
        XCTAssertFalse(peerOnly.exchangeFinished)
        XCTAssertFalse(peerOnly.complete)
        try peerOnly.checkExplicitRefusal()

        let noTrustReply = TrustResult(txOk: false, rxOk: false)
        XCTAssertTrue(noTrustReply.keyRefused(canaryAnswered: true))
        XCTAssertFalse(noTrustReply.keyRefused(canaryAnswered: false))
    }

    func testNormalCompletionStillRequiresBothTrustDirections() throws {
        let acceptedOnly = TrustResult(txOk: true, rxOk: false)
        XCTAssertFalse(acceptedOnly.complete)
        XCTAssertFalse(acceptedOnly.exchangeFinished)
        XCTAssertFalse(acceptedOnly.keyRefused(canaryAnswered: true))

        let complete = TrustResult(txOk: true, rxOk: true)
        XCTAssertTrue(complete.complete)
        XCTAssertTrue(complete.exchangeFinished)
        XCTAssertFalse(complete.keyRefused(canaryAnswered: false))
        try complete.checkExplicitRefusal()
    }
}
