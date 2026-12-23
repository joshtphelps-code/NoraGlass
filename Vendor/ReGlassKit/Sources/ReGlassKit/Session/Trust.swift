import Foundation

/// Which direction of the svc36 trust exchange completed.
struct TrustResult: Sendable, Equatable {
    /// The glasses accepted our owner credential.
    let txOk: Bool
    /// The glasses sent a credential of their own, which we acknowledged.
    let rxOk: Bool
    /// The status the glasses answered our credential with, when it was not success. Nil when they said nothing.
    let refusal: Int?

    init(txOk: Bool, rxOk: Bool, refusal: Int? = nil) {
        self.txOk = txOk
        self.rxOk = rxOk
        self.refusal = refusal
    }

    /// Both directions completed.
    var complete: Bool { txOk && rxOk }

    /// These two explicit responses reject our credential even when the peer sends no credential of its own.
    /// Silence, unknown statuses and temporary availability failures remain inconclusive. Acceptance wins.
    var explicitlyRefused: Bool {
        guard !txOk else { return false }
        return refusal == IdentityStatus.invalidAppIdentity || refusal == IdentityStatus.invalidSignature
    }

    /// Stop waiting after success in both directions or a known, explicit credential refusal.
    var exchangeFinished: Bool { complete || explicitlyRefused }

    /// Keep the existing peer/canary evidence rule, while also recognizing an explicit credential refusal.
    func keyRefused(canaryAnswered: Bool) -> Bool {
        !txOk && (explicitlyRefused || rxOk || canaryAnswered)
    }

    /// Reject before EndLinkSetup; returning normally does not mean either direction of trust succeeded.
    func checkExplicitRefusal() throws {
        if explicitlyRefused { throw ReGlassError.keyRefused }
    }
}

/// The svc36 exchange the session runs between the handshake and EndLinkSetup. The Identity layer supplies the
/// body (it holds the owner key); it signs `binding.primary()` and reports which directions completed. It must
/// bound its own wait and leave any unrelated messages on the multiplexer (via pushback).
typealias TrustHook = @Sendable (DataXMultiplexer, HandshakeBinding) async throws -> TrustResult

/// Runs for every message of one service before the message is published. May send replies on the multiplexer.
typealias ServiceHandler = @Sendable (DataXMessage, DataXMultiplexer) async throws -> Void
