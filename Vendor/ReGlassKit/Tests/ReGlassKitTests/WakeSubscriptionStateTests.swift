import Foundation
@testable import ReGlassKit
import XCTest

/// Synthetic connection transitions: never creates a CBCentralManager, connects, or reads saved data.
final class WakeSubscriptionStateTests: XCTestCase {
    private let firstDevice = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let secondDevice = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

    func testDuplicateRequestsAreSuppressedUntilDisconnect() throws {
        var state = WakeSubscriptionState()
        let first = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertNil(state.begin(for: firstDevice))
        XCTAssertTrue(state.complete(first, succeeded: true))
        XCTAssertNil(state.begin(for: firstDevice))

        state.invalidate(firstDevice)
        let reconnected = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertNotEqual(first, reconnected)
    }

    func testDisconnectDuringSubscriptionAllowsNewAttempt() throws {
        var state = WakeSubscriptionState()
        let dropped = try XCTUnwrap(state.begin(for: firstDevice))
        state.invalidate(firstDevice)
        let reconnected = try XCTUnwrap(state.begin(for: firstDevice))

        XCTAssertFalse(state.complete(dropped, succeeded: true))
        XCTAssertNil(state.begin(for: firstDevice), "The replacement attempt is still pending")
        XCTAssertTrue(state.complete(reconnected, succeeded: true))
        XCTAssertNil(state.begin(for: firstDevice))
    }

    func testLateFailureCannotClearReplacementAttempt() throws {
        var state = WakeSubscriptionState()
        let dropped = try XCTUnwrap(state.begin(for: firstDevice))
        state.invalidate(firstDevice)
        let reconnected = try XCTUnwrap(state.begin(for: firstDevice))

        XCTAssertFalse(state.complete(dropped, succeeded: false))
        XCTAssertNil(state.begin(for: firstDevice))
        XCTAssertTrue(state.complete(reconnected, succeeded: true))
    }

    func testRadioResetInvalidatesCompletedAndPendingSubscriptions() throws {
        var state = WakeSubscriptionState()
        let completed = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertTrue(state.complete(completed, succeeded: true))
        let pending = try XCTUnwrap(state.begin(for: secondDevice))

        state.invalidateAll()
        let firstAfterReset = try XCTUnwrap(state.begin(for: firstDevice))
        let secondAfterReset = try XCTUnwrap(state.begin(for: secondDevice))
        XCTAssertFalse(state.complete(pending, succeeded: true))
        XCTAssertFalse(state.complete(completed, succeeded: true))
        XCTAssertNil(state.begin(for: secondDevice))
        XCTAssertTrue(state.complete(firstAfterReset, succeeded: true))
        XCTAssertTrue(state.complete(secondAfterReset, succeeded: true))
    }

    func testCurrentFailureAllowsRetry() throws {
        var state = WakeSubscriptionState()
        let failed = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertTrue(state.complete(failed, succeeded: false))
        let retry = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertNotEqual(failed, retry)
        XCTAssertTrue(state.complete(retry, succeeded: true))
    }

    func testDisconnectDoesNotInvalidateOtherDevice() throws {
        var state = WakeSubscriptionState()
        let first = try XCTUnwrap(state.begin(for: firstDevice))
        let second = try XCTUnwrap(state.begin(for: secondDevice))
        state.invalidate(firstDevice)

        XCTAssertFalse(state.complete(first, succeeded: true))
        XCTAssertTrue(state.complete(second, succeeded: true))
        XCTAssertNil(state.begin(for: secondDevice))
        XCTAssertNotNil(state.begin(for: firstDevice))
    }

    func testReleasedConnectionIgnoresCompletionBeforeNextHold() throws {
        var state = WakeSubscriptionState()
        let released = try XCTUnwrap(state.begin(for: firstDevice))
        state.invalidate(firstDevice)
        XCTAssertFalse(state.complete(released, succeeded: true))
        XCTAssertNotNil(state.begin(for: firstDevice))
    }

    func testRepeatedCompletionCannotUndoSuccess() throws {
        var state = WakeSubscriptionState()
        let ticket = try XCTUnwrap(state.begin(for: firstDevice))
        XCTAssertTrue(state.complete(ticket, succeeded: true))
        XCTAssertFalse(state.complete(ticket, succeeded: false))
        XCTAssertNil(state.begin(for: firstDevice))
    }
}
