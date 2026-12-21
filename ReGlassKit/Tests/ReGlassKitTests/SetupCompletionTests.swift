import Foundation
@testable import ReGlassKit
import XCTest

/// Exercises the production completion boundaries with suspended sentinels, never real sessions or storage.
final class SetupCompletionTests: XCTestCase {
    func testSuccessfulVerificationCommitsOnlyAfterCleanupReturns() async throws {
        let entered = expectation(description: "cleanup entered")
        let release = CompletionGate()
        let order = Locked<[String]>([])
        let completion = Task {
            try await commitSetupAfterCleanup(stop: {
                order.withLock { $0.append("stopping") }
                entered.fulfill()
                await release.wait()
                order.withLock { $0.append("stopped") }
            }, commit: {
                order.withLock { $0.append("committed") }
                return 7
            })
        }
        await fulfillment(of: [entered], timeout: 2)
        XCTAssertEqual(order.current, ["stopping"])
        await release.open()
        let result = try await completion.value
        XCTAssertEqual(result, 7)
        XCTAssertEqual(order.current, ["stopping", "stopped", "committed"])
    }

    func testCancellationDuringCleanupDoesNotCommitOrReturnSuccess() async {
        let entered = expectation(description: "cleanup entered")
        let release = CompletionGate()
        let commits = Locked(0)
        let cleanedUp = Locked(false)
        let completion = Task {
            try await commitSetupAfterCleanup(stop: {
                entered.fulfill()
                // Deliberately ignores cancellation, like an already-running session teardown.
                await release.wait()
                cleanedUp.withLock { $0 = true }
            }, commit: {
                commits.withLock { $0 += 1 }
                return 7
            })
        }
        await fulfillment(of: [entered], timeout: 2)
        completion.cancel()
        await release.open()
        do {
            _ = try await completion.value
            XCTFail("Canceled setup returned success")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected cancellation, got \(type(of: error))")
        }
        XCTAssertTrue(cleanedUp.current)
        XCTAssertEqual(commits.current, 0)
    }

    @MainActor
    func testCurrentSuccessCanAdvanceAfterItsDelay() async {
        let delay = SetupCompletionDelay()
        var transitions = 0
        let completion = delay.schedule(after: {}, when: { true }, perform: { transitions += 1 })
        await completion.value
        XCTAssertEqual(transitions, 1)
    }

    @MainActor
    func testNavigationDuringDelayPreventsOldSuccessTransition() async {
        let entered = expectation(description: "delay entered")
        let release = CompletionGate()
        let delay = SetupCompletionDelay()
        var onSucceededSetupScreen = true
        var transitions = 0
        let completion = delay.schedule(after: {
            entered.fulfill()
            await release.wait()
        }, when: { onSucceededSetupScreen }, perform: { transitions += 1 })
        await fulfillment(of: [entered], timeout: 2)
        onSucceededSetupScreen = false
        await release.open()
        await completion.value
        XCTAssertEqual(transitions, 0)
    }

    @MainActor
    func testReplacementCannotBeOverwrittenByOldDelayIgnoringCancellation() async {
        let entered = expectation(description: "old delay entered")
        let release = CompletionGate()
        let delay = SetupCompletionDelay()
        var transitions: [String] = []
        let old = delay.schedule(after: {
            entered.fulfill()
            await release.wait()
        }, when: { true }, perform: { transitions.append("old") })
        await fulfillment(of: [entered], timeout: 2)
        let replacement = delay.schedule(after: {}, when: { true }, perform: { transitions.append("new") })
        await replacement.value
        await release.open()
        await old.value
        XCTAssertEqual(transitions, ["new"])
    }

    @MainActor
    func testCloseCancelsPendingDelayEvenIfWaitReturnsNormally() async {
        let entered = expectation(description: "delay entered")
        let release = CompletionGate()
        let delay = SetupCompletionDelay()
        var transitions = 0
        let completion = delay.schedule(after: {
            entered.fulfill()
            await release.wait()
        }, when: { true }, perform: { transitions += 1 })
        await fulfillment(of: [entered], timeout: 2)
        delay.cancel()
        await release.open()
        await completion.value
        XCTAssertEqual(transitions, 0)
    }
}

private actor CompletionGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        let ready = waiters
        waiters = []
        for waiter in ready { waiter.resume() }
    }
}
