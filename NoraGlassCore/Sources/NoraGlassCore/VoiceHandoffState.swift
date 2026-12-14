import Foundation

/// Retires asynchronous handoffs before a late cleanup or URL completion can act on a newer request.
/// The caller supplies a monotonic clock and owns the actual task/assertion; this type never schedules retries.
public struct VoiceHandoffState: Sendable {
    public struct Ticket: Hashable, Sendable {
        fileprivate let sequence: UInt64
    }

    public enum Outcome: Equatable, Sendable {
        case accepted, declined, timedOut, expired, cancelled
    }

    private enum Phase: Sendable { case preparing, opening }
    private struct Attempt: Sendable {
        let ticket: Ticket
        let deadline: TimeInterval
        var phase: Phase = .preparing
    }

    public let timeout: TimeInterval
    private var nextSequence: UInt64 = 0
    private var attempt: Attempt?
    public private(set) var lastOutcome: Outcome?
    public var currentTicket: Ticket? { attempt?.ticket }

    public init(timeout: TimeInterval = 10) {
        self.timeout = timeout.isFinite && timeout > 0 ? timeout : 10
    }

    public mutating func begin(uptime: TimeInterval) -> Ticket? {
        guard attempt == nil, uptime.isFinite, uptime >= 0 else { return nil }
        nextSequence &+= 1
        let ticket = Ticket(sequence: nextSequence)
        attempt = Attempt(ticket: ticket, deadline: uptime + timeout)
        lastOutcome = nil
        return ticket
    }

    public func isCurrent(_ ticket: Ticket) -> Bool { attempt?.ticket == ticket }

    public func hasExpired(_ ticket: Ticket, uptime: TimeInterval) -> Bool {
        guard let attempt, attempt.ticket == ticket else { return false }
        return !uptime.isFinite || uptime >= attempt.deadline
    }

    /// Only one URL-open submission may follow successful cleanup, and never after the deadline.
    public mutating func claimOpen(_ ticket: Ticket, uptime: TimeInterval) -> Bool {
        guard var current = attempt, current.ticket == ticket, current.phase == .preparing,
              !hasExpired(ticket, uptime: uptime) else { return false }
        current.phase = .opening
        attempt = current
        return true
    }

    /// The callback can arrive after a deadline whose timer was delayed by suspension or a busy main thread.
    public func urlOutcome(_ ticket: Ticket, accepted: Bool, uptime: TimeInterval) -> Outcome? {
        guard let current = attempt, current.ticket == ticket, current.phase == .opening else { return nil }
        return hasExpired(ticket, uptime: uptime) ? .timedOut : (accepted ? .accepted : .declined)
    }

    /// A terminal result applies once, only to the matching request. URL results require an actual submission.
    @discardableResult
    public mutating func finish(_ ticket: Ticket, outcome: Outcome) -> Bool {
        guard let current = attempt, current.ticket == ticket else { return false }
        if outcome == .accepted || outcome == .declined, current.phase != .opening { return false }
        attempt = nil
        lastOutcome = outcome
        return true
    }
}
