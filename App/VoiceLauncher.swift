import Foundation
import NoraNativeCore
import SwiftUI
import UIKit

/// One handoff path for the screen button and authenticated glasses events.
@MainActor
final class VoiceLauncher: ObservableObject {
    @Published private(set) var status: String?
    @Published private(set) var isBusy = false
    private let audio: BluetoothAudio
    private var lastGlassesRequest: ContinuousClock.Instant?

    init(audio: BluetoothAudio) { self.audio = audio }

    func open(from source: String? = nil) async {
        guard !isBusy else { return }
        guard UIApplication.shared.applicationState == .active else {
            status = "Glasses activation received. Open NoraGlass to launch Voice; iOS may require unlocking."
            return
        }
        guard !audio.isRecording, !audio.isBusy else {
            status = "Stop the current recording or audio operation before starting Voice."
            return
        }
        let name = UserDefaults.standard.string(forKey: "shortcutName") ?? "Nora"
        guard let url = AppLinks.shortcut(named: name) else {
            status = "Enter the name of your existing Nora Shortcut."
            return
        }
        if source != nil {
            let now = ContinuousClock.now
            if let previous = lastGlassesRequest, previous.duration(to: now) < .seconds(2) { return }
            lastGlassesRequest = now
        }
        guard audio.prepareForVoice() else {
            status = "Audio could not be released. Stop playback and try again."
            return
        }
        isBusy = true
        defer { isBusy = false }
        let accepted = await UIApplication.shared.open(url, options: [:])
        status = accepted
            ? "Opened your Nora Shortcut. Confirm Voice and glasses audio in ChatGPT."
            : "Could not open Shortcuts. Check that your Nora Shortcut exists."
    }
}
