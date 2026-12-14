import Foundation
import NoraGlassCore
import ReGlassKit
import SwiftUI
import UIKit

/// Routes already-decoded events. It does not claim or change a glasses control, authenticate, or record audio.
@MainActor
final class ShortcutActionRouter: ObservableObject {
    static let shared = ShortcutActionRouter()

    @Published var mode: VoiceMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "noraglass.voice.mode")
            if mode != oldValue {
                cancelInputIfSelectionChanged()
                AssistantController.shared.refreshNoraGlassMode()
            }
        }
    }
    @Published var gesture: VoiceGesture {
        didSet {
            UserDefaults.standard.set(gesture.rawValue, forKey: "noraglass.voice.gesture")
            cancelInputIfSelectionChanged()
        }
    }
    @Published var shortcutName: String {
        didSet { UserDefaults.standard.set(shortcutName, forKey: "noraglass.voice.shortcut") }
    }
    @Published private(set) var status = "Ready to test the Nora Shortcut." {
        didSet {
            if !restoringDiagnostics {
                UserDefaults.standard.set("\(Date().formatted(date: .numeric, time: .standard)): \(String(status.prefix(400)))", forKey: "noraglass.diagnostic.outcome")
            }
        }
    }
    @Published private(set) var opening = false
    @Published private(set) var lastInput = "No glasses input received this run." {
        didSet {
            if !restoringDiagnostics { UserDefaults.standard.set(String(lastInput.prefix(512)), forKey: "noraglass.diagnostic.receipt") }
        }
    }

    private var inputs: Task<Void, Never>?
    private var generation = 0
    private var debouncer = ActivationDebouncer()
    private var handoff = VoiceHandoffState(timeout: 10)
    private var handoffTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var activeReceipt: Receipt?
    private var activeInput: SelectedInput?
    private var restoringDiagnostics = true

    private struct Receipt {
        let source: String
        let state: String
        let uptime: TimeInterval
    }

    private struct SelectedInput {
        let generation: Int
        let gesture: VoiceGesture
    }

    private init() {
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: "noraglass.voice.mode").flatMap(VoiceMode.init(rawValue:)) ?? .shortcut
        gesture = defaults.string(forKey: "noraglass.voice.gesture").flatMap(VoiceGesture.init(rawValue:)) ?? .actionButton
        shortcutName = defaults.string(forKey: "noraglass.voice.shortcut") ?? "Nora"
        if let previous = defaults.string(forKey: "noraglass.diagnostic.receipt") { lastInput = "Previous receipt: \(previous)" }
        if let previous = defaults.string(forKey: "noraglass.diagnostic.outcome") { status = "Previous outcome: \(previous)" }
        restoringDiagnostics = false
    }

    func attach(_ connection: GlassesConnection) {
        detach()
        let mine = generation
        let stream = connection.inputs()
        inputs = Task { [weak self] in
            for await event in stream {
                guard let self, self.generation == mine else { return }
                self.received(event)
            }
        }
    }

    func detach() {
        generation += 1
        inputs?.cancel()
        inputs = nil
        if activeInput != nil, let ticket = handoff.currentTicket { finish(ticket, outcome: .cancelled) }
    }

    private func received(_ event: GlassesInputEvent) {
        let receipt = observe(event.kind.description, phoneReceivedAt: event.at)
        let received: VoiceGesture
        switch event.kind {
        case .actionButton: received = .actionButton
        case .actionButtonLong: received = .actionButtonLong
        case .hold: received = .touchHold
        default: return
        }
        guard VoiceRouting.action(mode: mode, selected: gesture, received: received) == .shortcut else { return }
        activate(receipt, selected: SelectedInput(generation: generation, gesture: received))
    }

    /// Upstream cannot identify whether this came from a wake word or touchpad assistant invocation.
    func assistantActivated(releasingTurn: @escaping @MainActor () async -> Bool) {
        // Observe synchronously, before endTurn can suspend. This is receipt by the app, not the physical press time.
        let receipt = observe("assistant activation (physical source unknown)")
        guard VoiceRouting.action(mode: mode, selected: gesture, received: .assistantActivation) == .shortcut else {
            if !opening { status = "Observed assistant activation in \(receipt.state); this gesture is not selected, so no Shortcut was requested." }
            GlassesController.shared.log.add("NoraGlass: assistant activation observed but not selected; closing its turn")
            releaseWithoutHandoff(releasingTurn)
            return
        }
        activate(receipt, selected: SelectedInput(generation: generation, gesture: .assistantActivation), releasingTurn: releasingTurn)
    }

    /// This foreground control is usable before pairing and without any AI API keys.
    func testShortcut() { activate(observe("on-screen Voice button")) }

    private func activate(_ receipt: Receipt, selected: SelectedInput? = nil,
                          releasingTurn: (@MainActor () async -> Bool)? = nil) {
        guard !opening else { releaseWithoutHandoff(releasingTurn); return }
        guard !FollowUps.onACall else {
            releaseWithoutHandoff(releasingTurn)
            status = "End the phone call before starting Voice."
            return
        }
        guard let url = VoiceRouting.shortcutURL(name: shortcutName) else {
            releaseWithoutHandoff(releasingTurn)
            status = "Enter a Shortcut name between 1 and 200 characters."
            return
        }
        guard debouncer.accept(uptime: ProcessInfo.processInfo.systemUptime) else { releaseWithoutHandoff(releasingTurn); return }
        guard let ticket = handoff.begin(uptime: ProcessInfo.processInfo.systemUptime) else { releaseWithoutHandoff(releasingTurn); return }
        opening = true
        activeReceipt = receipt
        activeInput = selected
        status = "Received in \(receipt.state). Finishing NoraGlass audio before requesting Shortcuts…"
        // Public, finite protection for this one cleanup/handoff. It does not keep Bluetooth alive, unlock iOS,
        // or grant permission to launch another app from the background.
        let assertion = UIApplication.shared.beginBackgroundTask(withName: "NoraGlass Voice handoff") { [weak self] in
            self?.finish(ticket, outcome: .expired)
        }
        if handoff.isCurrent(ticket) {
            backgroundTask = assertion
        } else if assertion != .invalid {
            UIApplication.shared.endBackgroundTask(assertion)
        }
        guard handoff.isCurrent(ticket) else { releaseWithoutHandoff(releasingTurn); return }
        GlassesController.shared.log.add("NoraGlass: bounded handoff began in \(receipt.state); background time \(assertion == .invalid ? "unavailable" : "requested")")
        deadlineTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.finish(ticket, outcome: .timedOut)
        }
        handoffTask = Task { [weak self] in
            guard let self else { return }
            guard self.canContinue(ticket) else {
                self.releaseWithoutHandoff(releasingTurn)
                return
            }
            if let releasingTurn {
                let sameLink = await releasingTurn()
                guard self.canContinue(ticket) else { return }
                guard sameLink else { return self.finish(ticket, outcome: .cancelled) }
            }
            let recordingReleased = await LocalRecordingController.shared.prepareForVoiceHandoff()
            guard self.canContinue(ticket) else { return }
            guard recordingReleased else { return self.finish(ticket, outcome: .cancelled) }
            let released = await AssistantController.shared.prepareForExternalAudio()
            guard self.canContinue(ticket) else { return }
            guard released else { return self.finish(ticket, outcome: .cancelled) }
            guard self.handoff.claimOpen(ticket, uptime: ProcessInfo.processInfo.systemUptime) else {
                return self.finish(ticket, outcome: .timedOut)
            }
            self.status = "Requesting Shortcuts from \(Self.applicationState) after an event received in \(receipt.state)…"
            GlassesController.shared.log.add("NoraGlass: URL handoff submitted from \(Self.applicationState); source \(receipt.source); receipt state \(receipt.state)")
            // iOS decides whether opening another app is allowed in this state. No unlock/background bypass.
            UIApplication.shared.open(url, options: [:]) { [weak self] accepted in
                Task { @MainActor in
                    guard let self, let outcome = self.handoff.urlOutcome(ticket, accepted: accepted, uptime: ProcessInfo.processInfo.systemUptime) else { return }
                    self.finish(ticket, outcome: outcome)
                }
            }
        }
    }

    private func observe(_ source: String, phoneReceivedAt: Date? = nil) -> Receipt {
        let now = Date()
        let state = Self.applicationState
        let delay = phoneReceivedAt.map { " Phone event \($0.formatted(date: .omitted, time: .standard)); router delay \(Int(max(0, now.timeIntervalSince($0)) * 1_000)) ms." } ?? ""
        lastInput = "\(source) observed \(now.formatted(date: .numeric, time: .standard)); app \(state).\(delay)"
        GlassesController.shared.log.add("NoraGlass: \(lastInput)")
        return Receipt(source: source, state: state, uptime: ProcessInfo.processInfo.systemUptime)
    }

    /// Every Shortcut-mode assistant wake must close its turn, including ignored/duplicate/invalid requests.
    private func releaseWithoutHandoff(_ releasingTurn: (@MainActor () async -> Bool)?) {
        guard let releasingTurn else { return }
        Task { _ = await releasingTurn() }
    }

    private func canContinue(_ ticket: VoiceHandoffState.Ticket) -> Bool {
        guard handoff.isCurrent(ticket) else { return false }
        if handoff.hasExpired(ticket, uptime: ProcessInfo.processInfo.systemUptime) {
            finish(ticket, outcome: .timedOut)
            return false
        }
        if Task.isCancelled || !inputSelectionIsCurrent {
            finish(ticket, outcome: .cancelled)
            return false
        }
        return true
    }

    private var inputSelectionIsCurrent: Bool {
        guard let activeInput else { return true } // An explicit screen button works before pairing and in either mode.
        return activeInput.generation == generation
            && VoiceRouting.action(mode: mode, selected: gesture, received: activeInput.gesture) == .shortcut
    }

    private func cancelInputIfSelectionChanged() {
        if !inputSelectionIsCurrent, let ticket = handoff.currentTicket { finish(ticket, outcome: .cancelled) }
    }

    private func finish(_ ticket: VoiceHandoffState.Ticket, outcome: VoiceHandoffState.Outcome) {
        // Retire the token first. A late endTurn/cleanup/URL callback cannot affect a newer explicit request.
        guard handoff.finish(ticket, outcome: outcome) else { return }
        let context = activeReceipt.map { "received in \($0.state), \(Int(max(0, ProcessInfo.processInfo.systemUptime - $0.uptime) * 1_000)) ms elapsed" } ?? "receipt unavailable"
        activeReceipt = nil
        activeInput = nil
        opening = false
        deadlineTask?.cancel()
        deadlineTask = nil
        handoffTask?.cancel()
        handoffTask = nil
        let assertion = backgroundTask
        backgroundTask = .invalid
        if assertion != .invalid { UIApplication.shared.endBackgroundTask(assertion) }
        switch outcome {
        case .accepted:
            status = "iOS accepted the Shortcuts handoff (\(context)). Confirm ChatGPT Voice startup and its audio route."
        case .declined:
            status = "iOS declined the handoff (\(context)). Open NoraGlass and unlock the iPhone, or say ‘Hey Siri, Nora’."
        case .timedOut:
            status = "Handoff timed out without confirmation (\(context)). Open NoraGlass and retry explicitly; Voice startup is unverified."
        case .expired:
            status = "iOS ended the handoff execution window (\(context)). Open NoraGlass and retry explicitly; Voice startup is unverified."
        case .cancelled:
            status = "Handoff canceled because its source changed (\(context)). No launch confirmation was received."
        }
        GlassesController.shared.log.add("NoraGlass: \(status)")
    }

    private static var applicationState: String {
        switch UIApplication.shared.applicationState {
        case .active: return "foreground"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }
}

extension VoiceGesture {
    var label: String {
        switch self {
        case .actionButton: return "Action button release"
        case .actionButtonLong: return "Action button long release"
        case .touchHold: return "Touchpad hold"
        case .assistantActivation: return "Assistant activation (source unknown)"
        }
    }
}
