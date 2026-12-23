import Foundation
@testable import ReGlassKit
import XCTest

/// Synthetic link events only: no session, transport, account, key, Keychain or identity-store operations.
final class SetupVerificationStateTests: XCTestCase {
    private let serial = "synthetic-expected"

    private func info(_ serial: String) -> LinkEvent {
        .serviceMessage(service: DataXService.peerBuildInfo, type: PeerBuildInfoMessageType.peerDeviceInfo,
                        payload: Wire.fieldBytes(2, Array(serial.utf8)))
    }

    private func battery(_ percent: Int = 42) throws -> LinkEvent {
        .serviceMessage(service: DataXService.status, type: 2005,
                        payload: Wire.fieldBytes(1, try Wire.fieldVarint(3, Int64(percent))))
    }

    private func receive(_ event: LinkEvent, into state: inout SetupVerificationState,
                         trusted: Bool = false, refused: Bool = false,
                         canaryRefused: Bool = false) throws -> SetupVerificationState.Update {
        try state.receive(event, trustComplete: trusted, keyRefused: refused, keyRefusedWithCanary: canaryRefused)
    }

    func testProgressFollowsObservedConnectionStates() throws {
        var state = SetupVerificationState(expectedSerial: serial)
        XCTAssertEqual(try receive(.state(.connecting, reason: ""), into: &state).stage, .connect)
        XCTAssertEqual(try receive(.state(.linkSetup, reason: ""), into: &state).stage, .secure)
        XCTAssertEqual(try receive(.state(.trust, reason: ""), into: &state).stage, .secure)
        let ready = try receive(.state(.ready, reason: ""), into: &state)
        XCTAssertEqual(ready.stage, .finish)
        XCTAssertTrue(ready.requestReadings)
        XCTAssertNil(ready.verified)
    }

    func testTypedBluetoothFailuresAreNotHiddenUntilOverallTimeout() {
        let failures: [ReGlassError] = [.bluetoothUnsupported, .bluetoothOff, .bluetoothDenied,
                                       .glassesUnknown, .noAnswer, .pairingDeclined]
        for failure in failures {
            var state = SetupVerificationState(expectedSerial: serial)
            XCTAssertThrowsError(try receive(.connectFailure(failure), into: &state)) {
                XCTAssertEqual($0 as? ReGlassError, failure)
            }
        }
    }

    func testKnownRefusalEndsAtLostOrReadyWithoutWaitingForReadings() {
        for link in [LinkState.lost, .disconnected, .ready] {
            var state = SetupVerificationState(expectedSerial: serial)
            XCTAssertThrowsError(try receive(.state(link, reason: ""), into: &state, refused: true)) {
                XCTAssertEqual($0 as? ReGlassError, .keyRefused)
            }
        }
    }

    func testIncompleteTrustWithoutKnownRefusalRemainsUnverified() throws {
        var state = SetupVerificationState(expectedSerial: serial)
        XCTAssertNil(try receive(.state(.lost, reason: "synthetic"), into: &state).verified)
        _ = try receive(.state(.ready, reason: ""), into: &state)
        _ = try receive(info(serial), into: &state)
        XCTAssertNil(try receive(battery(), into: &state).verified)
    }

    func testSuccessRequiresReadyTrustMatchingSerialAndBattery() throws {
        var state = SetupVerificationState(expectedSerial: serial)
        XCTAssertNil(try receive(info(serial), into: &state, trusted: true).verified)
        XCTAssertNil(try receive(battery(), into: &state, trusted: true).verified)
        let verified = try receive(.state(.ready, reason: ""), into: &state, trusted: true).verified
        XCTAssertEqual(verified?.battery, 42)
        XCTAssertEqual(verified?.info.serial, serial)

        var missingReadings = SetupVerificationState(expectedSerial: serial)
        XCTAssertNil(try receive(.state(.ready, reason: ""), into: &missingReadings, trusted: true).verified)
        XCTAssertNil(try receive(info(serial), into: &missingReadings, trusted: true).verified)
        XCTAssertEqual(try receive(battery(0), into: &missingReadings, trusted: true).verified?.battery, 0)
    }

    func testWrongSerialAndCanaryRefusalStillStopVerification() {
        var wrong = SetupVerificationState(expectedSerial: serial)
        XCTAssertThrowsError(try receive(info("synthetic-other"), into: &wrong, trusted: true)) {
            XCTAssertEqual($0 as? ReGlassError, .serialMismatch)
        }
        var refused = SetupVerificationState(expectedSerial: serial)
        XCTAssertThrowsError(try receive(info(serial), into: &refused, canaryRefused: true)) {
            XCTAssertEqual($0 as? ReGlassError, .keyRefused)
        }
    }

    func testMissingSerialCannotCompleteEvenWithReadyTrustAndBattery() throws {
        var state = SetupVerificationState(expectedSerial: serial)
        _ = try receive(.state(.ready, reason: ""), into: &state, trusted: true)
        _ = try receive(battery(), into: &state, trusted: true)
        XCTAssertNil(try receive(info(""), into: &state, trusted: true).verified)
        XCTAssertEqual(try receive(info(serial), into: &state, trusted: true).verified?.info.serial, serial)
    }

    func testNewAttemptReturnsToConnectingAndCannotReuseOldReadings() throws {
        var state = SetupVerificationState(expectedSerial: serial)
        _ = try receive(.state(.ready, reason: ""), into: &state, trusted: true)
        _ = try receive(info(serial), into: &state, trusted: true)
        XCTAssertNotNil(try receive(battery(), into: &state, trusted: true).verified)
        XCTAssertEqual(try receive(.state(.connecting, reason: ""), into: &state).stage, .connect)
        XCTAssertNil(try receive(.state(.ready, reason: ""), into: &state, trusted: true).verified)
        XCTAssertNil(try receive(battery(), into: &state, trusted: true).verified)
        XCTAssertNotNil(try receive(info(serial), into: &state, trusted: true).verified)
    }
}
