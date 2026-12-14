import XCTest
@testable import NoraGlassCore

final class VoiceHandoffStateTests: XCTestCase {
    func testForegroundCompletionAllowsANewExplicitRequest() throws {
        var state = VoiceHandoffState()
        let first = try XCTUnwrap(state.begin(uptime: 100))
        XCTAssertNil(state.begin(uptime: 100.1), "An active handoff must not queue a second open")
        XCTAssertTrue(state.claimOpen(first, uptime: 100.5))
        XCTAssertFalse(state.claimOpen(first, uptime: 100.6), "A request may submit its URL only once")
        XCTAssertTrue(state.finish(first, outcome: .accepted))
        let second = try XCTUnwrap(state.begin(uptime: 103))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(state.claimOpen(second, uptime: 103.1))
    }

    func testTimedOutCleanupCannotLaunchOrCompleteANewerRequest() throws {
        var state = VoiceHandoffState(timeout: 10)
        let old = try XCTUnwrap(state.begin(uptime: 10))
        XCTAssertTrue(state.hasExpired(old, uptime: 20))
        XCTAssertTrue(state.finish(old, outcome: .timedOut))
        let current = try XCTUnwrap(state.begin(uptime: 21))
        XCTAssertFalse(state.claimOpen(old, uptime: 21.1), "Late cleanup must not launch the retired request")
        XCTAssertFalse(state.finish(old, outcome: .accepted), "A late callback must not clear the new busy state")
        XCTAssertTrue(state.isCurrent(current))
        XCTAssertTrue(state.claimOpen(current, uptime: 21.2))
    }

    func testCancelledInputCannotOpenAfterDisconnect() throws {
        var state = VoiceHandoffState()
        let ticket = try XCTUnwrap(state.begin(uptime: 5))
        XCTAssertTrue(state.finish(ticket, outcome: .cancelled))
        XCTAssertFalse(state.claimOpen(ticket, uptime: 6))
        XCTAssertFalse(state.finish(ticket, outcome: .declined))
        XCTAssertEqual(state.lastOutcome, .cancelled)
    }

    func testExpirationAndDeadlineCleanupAreIdempotent() throws {
        var state = VoiceHandoffState()
        let ticket = try XCTUnwrap(state.begin(uptime: 5))
        XCTAssertTrue(state.claimOpen(ticket, uptime: 6))
        XCTAssertTrue(state.finish(ticket, outcome: .expired))
        XCTAssertFalse(state.finish(ticket, outcome: .timedOut))
        XCTAssertFalse(state.finish(ticket, outcome: .accepted))
        XCTAssertNil(state.currentTicket)
        XCTAssertEqual(state.lastOutcome, .expired)
    }

    func testElapsedDeadlineRefusesOpenEvenIfTimerHasNotRun() throws {
        var state = VoiceHandoffState(timeout: 10)
        let ticket = try XCTUnwrap(state.begin(uptime: 5))
        XCTAssertFalse(state.claimOpen(ticket, uptime: 15), "Suspension can delay a timer; the monotonic deadline still applies")
        XCTAssertTrue(state.finish(ticket, outcome: .timedOut))
    }

    func testURLSuccessCannotBeReportedBeforeSubmission() throws {
        var state = VoiceHandoffState()
        let ticket = try XCTUnwrap(state.begin(uptime: 5))
        XCTAssertFalse(state.finish(ticket, outcome: .accepted))
        XCTAssertFalse(state.finish(ticket, outcome: .declined))
        XCTAssertTrue(state.isCurrent(ticket))
        XCTAssertTrue(state.finish(ticket, outcome: .cancelled))
    }

    func testLateURLCallbackTimesOutEvenBeforeDeadlineTimerExecutes() throws {
        var state = VoiceHandoffState(timeout: 10)
        let ticket = try XCTUnwrap(state.begin(uptime: 5))
        XCTAssertTrue(state.claimOpen(ticket, uptime: 6))
        XCTAssertEqual(state.urlOutcome(ticket, accepted: true, uptime: 15), .timedOut)
        XCTAssertEqual(state.urlOutcome(ticket, accepted: false, uptime: 15), .timedOut)
        XCTAssertEqual(state.urlOutcome(ticket, accepted: true, uptime: 14.9), .accepted)
    }

    func testRetiredURLCallbackHasNoOutcomeForANewAttempt() throws {
        var state = VoiceHandoffState()
        let old = try XCTUnwrap(state.begin(uptime: 1))
        XCTAssertTrue(state.claimOpen(old, uptime: 2))
        XCTAssertTrue(state.finish(old, outcome: .expired))
        let current = try XCTUnwrap(state.begin(uptime: 12))
        XCTAssertNil(state.urlOutcome(old, accepted: true, uptime: 13))
        XCTAssertTrue(state.isCurrent(current))
    }
}
