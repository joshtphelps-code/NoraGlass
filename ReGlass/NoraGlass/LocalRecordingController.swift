import AVFoundation
import Combine
import Foundation
import UIKit

/// Explicit, foreground-only recordings from the iPhone microphone. This does not open the glasses' microphone,
/// listen for gestures, transcribe, upload, or resume after an interruption. An owner must first test Voice on the
/// device, then confirm permission to record for every session in `LocalRecordingsView`.
@MainActor
final class LocalRecordingController: NSObject, ObservableObject {
    static let shared = LocalRecordingController()

    struct Recording: Identifiable {
        var id: String { url.lastPathComponent }
        let url: URL
        let date: Date
        let bytes: Int64
    }

    @Published private(set) var isRecording = false
    @Published private(set) var isPreparing = false
    @Published private(set) var startedAt: Date?
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var playingID: String?
    @Published private(set) var status = "Not recording."
    @Published private(set) var problem: String?
    @Published private(set) var inputName = "iPhone microphone"

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var cue: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var generation = 0
    private var sessionOwned = false
    private var activeURL: URL?
    private var maximumLengthTask: Task<Void, Never>?
    private var handingOff = false
    private static let maximumSeconds: TimeInterval = 60 * 60

    private static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NoraGlass/Recordings", isDirectory: true)
    }

    private override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init)
            guard type == .began else { return }
            MainActor.assumeIsolated { self?.stop(reason: "Stopped by an audio interruption.") }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap(AVAudioSession.RouteChangeReason.init)
            guard reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.stop(reason: "Stopped because an audio device disconnected.") }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop(reason: "Stopped because audio services restarted.") }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop(reason: "Stopped when NoraGlass left the foreground.") }
        })
        reload()
    }

    /// Only the per-session confirmation's Record action may call this. Permission is requested here, never on
    /// launch or when a glasses event arrives. Starting leaves the upstream assistant suspended.
    func start(authorizedForThisSession: Bool) async {
        guard authorizedForThisSession, !isRecording, !isPreparing, !handingOff else { return }
        guard UIApplication.shared.applicationState == .active else {
            problem = "Open NoraGlass and keep it on screen to record."
            return
        }
        generation += 1
        let ticket = generation
        isPreparing = true
        problem = nil
        status = "Preparing. Microphone is not recording yet."
        defer { if ticket == generation { isPreparing = false } }
        let permitted: Bool
        switch AVAudioApplication.shared.recordPermission {
        case .granted: permitted = true
        case .undetermined: permitted = await AVAudioApplication.requestRecordPermission()
        default: permitted = false
        }
        guard ticket == generation else { return }
        guard permitted else {
            status = "Not recording."
            problem = "Microphone access is off. Allow it in iPhone Settings to make a recording."
            return
        }
        let released = await AssistantController.shared.prepareForExternalAudio()
        guard ticket == generation, UIApplication.shared.applicationState == .active else { return }
        guard released else {
            status = "Not recording."
            problem = "Audio cleanup was canceled or superseded. End other audio and start again explicitly."
            return
        }
        stopPlayback()
        let session = AVAudioSession.sharedInstance()
        guard !session.isOtherAudioPlaying else {
            status = "Not recording."
            problem = "End ChatGPT Voice and stop other audio before recording."
            return
        }
        do {
            try Self.prepareDirectory()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker, .allowBluetoothA2DP])
            // No mixWithOthers and no HFP: iOS arbitrates exclusive microphone use, and the source is the phone.
            try session.setActive(true)
            sessionOwned = true
            guard let microphone = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else {
                throw RecordingFailure.noPhoneMicrophone
            }
            try session.setPreferredInput(microphone)
            guard session.currentRoute.inputs.first?.portType == .builtInMic else {
                throw RecordingFailure.noPhoneMicrophone
            }
            inputName = "iPhone microphone"
            guard session.outputVolume > 0 else { throw RecordingFailure.muted }
            let url = Self.directory.appendingPathComponent(Self.fileName())
            let recording = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ])
            recording.delegate = self
            guard recording.prepareToRecord() else { throw RecordingFailure.recorderRefused }
            activeURL = url
            recorder = recording
            // Protection is set before the first audio frame is written. The finished file is locked completely.
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen],
                                                 ofItemAtPath: url.path)
            try Self.excludeFromBackup(url)
            try playCue(starting: true)
            status = "Start sound. Microphone is not recording yet."
            try await Task.sleep(for: .milliseconds(400))
            guard ticket == generation, UIApplication.shared.applicationState == .active else {
                if ticket == generation { stop(reason: "Start canceled.", audible: false) }
                return
            }
            cue = nil
            guard recording.record() else { throw RecordingFailure.recorderRefused }
            isRecording = true
            startedAt = Date()
            status = "Recording from the iPhone microphone."
            maximumLengthTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.maximumSeconds))
                guard !Task.isCancelled else { return }
                self?.stop(reason: "Saved at the one-hour recording limit.")
            }
        } catch {
            stop(reason: "Not recording.", audible: false)
            problem = (error as? RecordingFailure)?.message ?? "Recording could not start or save. Try again while the iPhone is unlocked."
        }
    }

    /// Finalizes once and never restarts. During an interruption iOS may prevent the stop sound; the status is kept.
    func stop(reason: String = "Recording saved.", audible: Bool = true) {
        let wasRecording = isRecording
        let wasPreparing = isPreparing
        generation += 1
        maximumLengthTask?.cancel()
        maximumLengthTask = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        isPreparing = false
        startedAt = nil
        cue?.stop()
        cue = nil
        if let url = activeURL {
            do {
                if wasRecording {
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                         ofItemAtPath: url.path)
                    try Self.excludeFromBackup(url)
                } else if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                problem = "The recording could not be finalized securely. Check local storage while the iPhone is unlocked."
            }
        }
        activeURL = nil
        stopPlayback()
        if wasRecording || wasPreparing { status = reason }
        reload()
        if wasRecording, audible, sessionOwned {
            do {
                try playCue(starting: false)
                let ticket = generation
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(400))
                    guard let self, ticket == self.generation else { return }
                    self.cue = nil
                    self.releaseSession()
                }
            } catch {
                problem = "Recording stopped. iOS could not play the stop sound."
                releaseSession()
            }
        } else {
            releaseSession()
        }
    }

    func glassesDisconnected() { stop(reason: "Stopped because the glasses disconnected.") }

    /// Normal Voice path: finalizes first, lets the audible stop cue finish, then releases the session before the
    /// URL handoff. A system interruption can suppress the cue; recording still stops and the status remains visible.
    @discardableResult
    func prepareForVoiceHandoff() async -> Bool {
        guard !handingOff else { return false }
        handingOff = true
        defer { handingOff = false }
        let wasRecording = isRecording
        stop(reason: "Saved before opening ChatGPT Voice.")
        let ticket = generation
        if wasRecording {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return false }
        }
        guard ticket == generation, !Task.isCancelled else { return false }
        cue?.stop()
        cue = nil
        releaseSession()
        return true
    }

    /// Called before handing control to Shortcuts. Nothing waits, resumes, or plays over ChatGPT's microphone.
    func suspendForVoiceHandoff() {
        stop(reason: "Saved before opening ChatGPT Voice.", audible: false)
    }

    func play(_ item: Recording) async {
        guard !isRecording, !isPreparing, !handingOff else { return }
        if playingID == item.id { stopPlayback(); releaseSession(); return }
        generation += 1
        let ticket = generation
        cue?.stop()
        cue = nil
        problem = nil
        let released = await AssistantController.shared.prepareForExternalAudio()
        guard ticket == generation, !isRecording, !isPreparing, !handingOff,
              UIApplication.shared.applicationState == .active else { return }
        guard released else {
            problem = "Audio cleanup was canceled or superseded. Try playback again explicitly."
            return
        }
        do {
            stopPlayback()
            let session = AVAudioSession.sharedInstance()
            guard !session.isOtherAudioPlaying else { throw RecordingFailure.otherAudio }
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            sessionOwned = true
            let playback = try AVAudioPlayer(contentsOf: item.url)
            playback.delegate = self
            guard playback.play() else { throw RecordingFailure.playerRefused }
            player = playback
            playingID = item.id
        } catch {
            problem = (error as? RecordingFailure)?.message ?? "This recording could not be played."
            releaseSession()
        }
    }

    func delete(_ item: Recording) {
        guard !isRecording, !isPreparing, item.url.deletingLastPathComponent().standardizedFileURL == Self.directory.standardizedFileURL else { return }
        if playingID == item.id { stopPlayback(); releaseSession() }
        do { try FileManager.default.removeItem(at: item.url); reload() }
        catch { problem = "This recording could not be deleted." }
    }

    func reload() {
        do {
            try Self.prepareDirectory()
            let urls = try FileManager.default.contentsOfDirectory(at: Self.directory,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])
            recordings = try urls.filter { $0.pathExtension == "m4a" && $0 != activeURL }.map { url in
                let values = try url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                return Recording(url: url, date: values.creationDate ?? .distantPast, bytes: Int64(values.fileSize ?? 0))
            }.sorted { $0.date > $1.date }
        } catch {
            problem = "Local recordings are unavailable. Unlock the iPhone and check available storage."
        }
    }

    private func stopPlayback() { player?.stop(); player = nil; playingID = nil }

    private func releaseSession() {
        guard sessionOwned else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        sessionOwned = false
    }

    private static func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        try excludeFromBackup(directory)
    }

    private static func excludeFromBackup(_ url: URL) throws {
        var protectedURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedURL.setResourceValues(values)
    }

    private static func fileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "Recording_\(formatter.string(from: Date()))_\(UUID().uuidString.prefix(8)).m4a"
    }

    private func playCue(starting: Bool) throws {
        let sound = try AVAudioPlayer(data: Self.cueData(starting: starting))
        sound.volume = 1
        guard sound.play() else { throw RecordingFailure.cueRefused }
        cue = sound
    }

    /// Generated two-tone PCM WAV. Ascending means start; descending means stop. No speech service or network.
    private static func cueData(starting: Bool) -> Data {
        let rate = 22_050
        let count = rate * 3 / 10
        var samples = Data()
        for index in 0..<count {
            let half = count / 2
            let position = index % half
            let frequency: Double = (index < half) == starting ? 660 : 880
            let envelope = min(1, Double(position) / 200) * min(1, Double(half - position) / 200)
            var value = Int16(sin(2 * .pi * frequency * Double(index) / Double(rate)) * envelope * 16_000).littleEndian
            withUnsafeBytes(of: &value) { samples.append(contentsOf: $0) }
        }
        var wav = Data()
        func append<T: FixedWidthInteger>(_ number: T) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8); append(UInt32(36 + samples.count))
        wav.append(contentsOf: "WAVEfmt ".utf8); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)); append(UInt32(rate)); append(UInt32(rate * 2))
        append(UInt16(2)); append(UInt16(16)); wav.append(contentsOf: "data".utf8)
        append(UInt32(samples.count)); wav.append(samples)
        return wav
    }

    private enum RecordingFailure: Error {
        case noPhoneMicrophone, muted, recorderRefused, playerRefused, cueRefused, otherAudio
        var message: String {
            switch self {
            case .noPhoneMicrophone: return "The iPhone microphone is unavailable. No recording started."
            case .muted: return "Turn up the audio volume so the recording start and stop sounds can be heard."
            case .recorderRefused: return "iOS could not start the microphone. End ChatGPT Voice and try again."
            case .playerRefused: return "iOS could not play this recording."
            case .cueRefused: return "The start sound could not play. No recording started."
            case .otherAudio: return "End ChatGPT Voice and stop other audio before playback."
            }
        }
    }
}

extension LocalRecordingController: AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder else { return }
            self.stop(reason: "Recording stopped because audio could not be encoded.")
            self.problem = "An audio error stopped the recording. Check the saved file before relying on it."
        }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        guard !flag else { return }
        Task { @MainActor [weak self] in
            guard let self, self.recorder === recorder else { return }
            self.stop(reason: "Recording stopped unexpectedly.")
            self.problem = "The recording may be incomplete. Check the saved file."
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.stopPlayback()
            self.releaseSession()
        }
    }
}
