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
            if mode != oldValue { AssistantController.shared.refreshNoraGlassMode() }
        }
    }
    @Published var gesture: VoiceGesture {
        didSet { UserDefaults.standard.set(gesture.rawValue, forKey: "noraglass.voice.gesture") }
    }
    @Published var shortcutName: String {
        didSet { UserDefaults.standard.set(shortcutName, forKey: "noraglass.voice.shortcut") }
    }
    @Published private(set) var status = "Ready to test the Nora Shortcut."
    @Published private(set) var opening = false
    @Published private(set) var lastInput = "No glasses input received this run."

    private var inputs: Task<Void, Never>?
    private var generation = 0
    private var debouncer = ActivationDebouncer()

    private init() {
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: "noraglass.voice.mode").flatMap(VoiceMode.init(rawValue:)) ?? .shortcut
        gesture = defaults.string(forKey: "noraglass.voice.gesture").flatMap(VoiceGesture.init(rawValue:)) ?? .actionButton
        shortcutName = defaults.string(forKey: "noraglass.voice.shortcut") ?? "Nora"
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
    }

    private func received(_ event: GlassesInputEvent) {
        lastInput = "Received \(event.kind.description) at \(event.at.formatted(date: .omitted, time: .standard))."
        let received: VoiceGesture
        switch event.kind {
        case .actionButton: received = .actionButton
        case .actionButtonLong: received = .actionButtonLong
        case .hold: received = .touchHold
        default: return
        }
        guard VoiceRouting.action(mode: mode, selected: gesture, received: received) == .shortcut else { return }
        activate(source: received.label)
    }

    /// Upstream cannot identify whether this came from a wake word or touchpad assistant invocation.
    func assistantActivated() {
        guard VoiceRouting.action(mode: mode, selected: gesture, received: .assistantActivation) == .shortcut else { return }
        lastInput = "Received assistant activation; its physical source is unknown."
        activate(source: "assistant activation")
    }

    /// This foreground control is usable before pairing and without any AI API keys.
    func testShortcut() { activate(source: "on-screen Voice button") }

    private func activate(source: String) {
        guard !opening else { return }
        guard !FollowUps.onACall else {
            status = "End the phone call before starting Voice."
            return
        }
        guard let url = VoiceRouting.shortcutURL(name: shortcutName) else {
            status = "Enter a Shortcut name between 1 and 200 characters."
            return
        }
        guard debouncer.accept(uptime: ProcessInfo.processInfo.systemUptime) else { return }
        opening = true
        status = "Releasing NoraGlass audio before opening Shortcuts…"
        Task {
            await LocalRecordingController.shared.prepareForVoiceHandoff()
            await AssistantController.shared.prepareForExternalAudio()
            GlassesController.shared.log.add("NoraGlass: Shortcut handoff requested by \(source)")
            // iOS decides whether opening another app is allowed in this state. No unlock/background bypass.
            UIApplication.shared.open(url, options: [:]) { [weak self] accepted in
                Task { @MainActor in
                    guard let self else { return }
                    self.opening = false
                    self.status = accepted
                        ? "iOS accepted the Shortcuts handoff. Confirm that ChatGPT Voice started and uses your glasses."
                        : "iOS declined the handoff. Unlock your iPhone, open NoraGlass and try again, or say ‘Hey Siri, Nora’."
                    GlassesController.shared.log.add("NoraGlass: Shortcuts handoff \(accepted ? "accepted" : "declined"); Voice startup unverified")
                }
            }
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
