import Foundation

/// Bookkeeping only, owned by BluetoothCentral's serial queue. No radio or device access.
/// Invalidating a connection retires its pending ticket as well as any completed subscription,
/// so a late success or failure cannot change a newer connection's subscription state.
struct WakeSubscriptionState: Sendable {
    struct Ticket: Equatable, Sendable {
        fileprivate let peripheral: UUID
        fileprivate let generation: UUID
    }

    private var subscribed: Set<UUID> = []
    private var pending: [UUID: Ticket] = [:]

    /// One pending or completed subscription per connection.
    mutating func begin(for peripheral: UUID) -> Ticket? {
        guard !subscribed.contains(peripheral), pending[peripheral] == nil else { return nil }
        let ticket = Ticket(peripheral: peripheral, generation: UUID())
        pending[peripheral] = ticket
        return ticket
    }

    /// Returns false for a retired or already completed attempt, leaving current work untouched.
    @discardableResult
    mutating func complete(_ ticket: Ticket, succeeded: Bool) -> Bool {
        guard pending[ticket.peripheral] == ticket else { return false }
        pending[ticket.peripheral] = nil
        if succeeded { subscribed.insert(ticket.peripheral) }
        return true
    }

    /// A disconnect, failed/new connection, or the last reconnecting holder being released.
    mutating func invalidate(_ peripheral: UUID) {
        subscribed.remove(peripheral)
        pending[peripheral] = nil
    }

    /// Bluetooth leaving poweredOn invalidates every connection, even without disconnect callbacks.
    mutating func invalidateAll() {
        subscribed.removeAll()
        pending.removeAll()
    }
}
