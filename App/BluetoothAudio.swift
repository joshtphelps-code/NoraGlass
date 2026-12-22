import AVFoundation
import Combine
import Foundation
import NoraNativeCore
import UIKit

@MainActor
final class BluetoothAudio: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    @Published private(set) var outputText = "Not checked"
    @Published private(set) var inputText = "Not checked"
    @Published private(set) var status = "Audio routes shown here belong to this app."
    @Published private(set) var isRecording = false
    @Published private(set) var isPlaying = false
    @Published private(set) var isBusy = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var hasRecording = false
    @Published private(set) var recordingDurationText = "No saved clip"

    private enum Failure: Error {
        case noHeadset, multipleHeadsets, wrongInput, noBluetoothOutput, storage, recording, playback, duration, inactive
        var message: String {
            switch self {
            case .noHeadset: "No Bluetooth call-audio microphone is available. Connect your headset in iOS first."
            case .multipleHeadsets: "More than one Bluetooth microphone is available. Disconnect the other Bluetooth headsets before retrying."
            case .wrongInput: "Bluetooth microphone input was not established. Recording did not start."
            case .noBluetoothOutput: "No Bluetooth audio output is selected. Choose your headset in iOS before playing the saved clip."
            case .storage: "Protected local audio storage is unavailable. The previous saved clip was kept."
            case .recording: "Recording could not be saved. The previous saved clip was kept."
            case .playback: "Playback could not start."
            case .duration: "The new clip was empty or exceeded five minutes. The previous saved clip was kept."
            case .inactive: "Recording was cancelled because the app is no longer active."
            }
        }
    }

    private struct SessionSettings {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions
    }

    // Tokens are immutable after creation; NotificationCenter removal is thread-safe.
    private final class Observations: @unchecked Sendable {
        let tokens: [NSObjectProtocol]
        init(_ tokens: [NSObjectProtocol]) { self.tokens = tokens }
        deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
    }

    private let audioSession = AVAudioSession.sharedInstance()
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var playbackRequiresBluetooth = false
    private var previousSettings: SessionSettings?
    private var sessionActivated = false
    // The selected port identity stays in RAM only; never publish, log or persist it.
    private var selectedHeadsetID: String?
    private var operation: UInt64 = 0
    private var clockTask: Task<Void, Never>?
    private var observations: Observations?

    override init() {
        super.init()
        let route = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in self?.routeChanged(reason: reason) }
        }
        let interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor [weak self] in
                guard value == AVAudioSession.InterruptionType.began.rawValue else { return }
                self?.cancelActiveAudio(message: "Audio stopped for an interruption. No automatic restart.")
            }
        }
        observations = Observations([route, interruption])
        refresh()
        reloadSavedClip()
    }

    deinit { clockTask?.cancel() }

    func refresh() {
        let route = audioSession.currentRoute
        outputText = AudioRoutePolicy.summary(route.outputs.map { Self.kind($0.portType) })
        inputText = AudioRoutePolicy.summary(route.inputs.map { Self.kind($0.portType) })
    }

    func playTestSound() {
        guard !isBusy, !isRecording, !isPlaying else { return }
        operation &+= 1
        isBusy = true
        do {
            try activate(category: .playback, mode: .default, options: [.mixWithOthers])
            let sound = try AVAudioPlayer(data: Self.testSound())
            sound.delegate = self
            player = sound
            playbackRequiresBluetooth = false
            guard sound.play() else { throw Failure.playback }
            isPlaying = true
            isBusy = false
            status = "Playing a short test sound. Confirm where you hear it."
            startClock()
            refresh()
        } catch {
            fail(error)
        }
    }

    func startRecording() async {
        guard !isBusy, !isRecording, !isPlaying else { return }
        operation &+= 1
        let generation = operation
        isBusy = true
        status = "Waiting for microphone permission. Recording has not started."
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard operation == generation else { return }
        guard allowed else {
            isBusy = false
            status = "Microphone permission was denied. Recording did not start."
            return
        }
        do {
            try requireActive(generation)
            try activate(category: .playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
            let choices = (audioSession.availableInputs ?? []).filter { $0.portType == .bluetoothHFP }
            guard choices.count == 1, let headset = choices.first else {
                throw choices.isEmpty ? Failure.noHeadset : Failure.multipleHeadsets
            }
            selectedHeadsetID = headset.uid
            try audioSession.setPreferredInput(headset)
            // Route establishment can lag setPreferredInput; wait only while this explicit request remains active.
            for _ in 0..<20 {
                try requireActive(generation)
                if hasHeadsetInput { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            try requireActive(generation)
            guard hasHeadsetInput else { throw Failure.wrongInput }
            let directory = try storageDirectory(create: true)
            try removePending()
            let pending = try LatestClipStore.managedURL(filename: LatestClipStore.pendingFilename, directory: directory)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000,
                AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
                AVEncoderBitRateKey: 48000
            ]
            let capture = try AVAudioRecorder(url: pending, settings: settings)
            capture.delegate = self
            recorder = capture
            guard capture.prepareToRecord() else { throw Failure.recording }
            try protect(pending)
            try requireActive(generation)
            guard hasHeadsetInput else { throw Failure.wrongInput }
            // Leave room for AAC container padding while enforcing a five-minute saved-file limit.
            guard capture.record(forDuration: AudioRoutePolicy.maximumRecordingDuration - 0.25) else {
                throw Failure.recording
            }
            isRecording = true
            isBusy = false
            elapsed = 0
            status = "Recording from Bluetooth call audio. Stop to save the new clip."
            startClock()
            refresh()
        } catch {
            guard operation == generation else { return }
            fail(error)
        }
    }

    func stopRecording() {
        guard isRecording else { return }
        finishRecording(success: true)
    }

    func stopForBackground() {
        cancelActiveAudio(message: "Audio stopped for background entry. Any unfinished capture was discarded.")
    }

    func stopAudio() {
        cancelActiveAudio(message: "Audio stopped.")
    }

    func prepareForVoice() -> Bool {
        if isRecording { finishRecording(success: true) }
        operation &+= 1
        stopPlayback()
        isBusy = false
        let released = releaseSession()
        refresh()
        status = released ? "Audio released for the Shortcut handoff." : "Audio could not be released. Try again before opening Voice."
        return released
    }

    func playLastRecording() {
        guard hasRecording, !isBusy, !isRecording, !isPlaying else { return }
        operation &+= 1
        isBusy = true
        do {
            let directory = try storageDirectory(create: false)
            let file = try LatestClipStore.managedURL(filename: LatestClipStore.latestFilename, directory: directory)
            let sound = try AVAudioPlayer(contentsOf: file)
            try activate(category: .playback, mode: .default, options: [.mixWithOthers])
            // Saved microphone audio must not unexpectedly fall back to the phone speaker.
            guard hasBluetoothOutput else { throw Failure.noBluetoothOutput }
            sound.delegate = self
            player = sound
            playbackRequiresBluetooth = true
            guard sound.play() else { throw Failure.playback }
            isPlaying = true
            isBusy = false
            status = "Playing the saved clip through the current Bluetooth audio route."
            startClock()
            refresh()
        } catch { fail(error) }
    }

    func deleteLastRecording() {
        guard !isBusy, !isRecording, !isPlaying else { return }
        do {
            let directory = try storageDirectory(create: false)
            let file = try LatestClipStore.managedURL(filename: LatestClipStore.latestFilename, directory: directory)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            reloadSavedClip()
            status = "Saved clip deleted."
        } catch { status = "The saved clip could not be deleted." }
    }

    private var hasHeadsetInput: Bool {
        let inputs = audioSession.currentRoute.inputs
        return AudioRoutePolicy.matchesSelectedHeadset(
            inputs: inputs.map { Self.kind($0.portType) }, selectedID: selectedHeadsetID,
            routeIDs: inputs.map(\.uid)
        )
    }

    private var hasBluetoothOutput: Bool {
        audioSession.currentRoute.outputs.contains {
            [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType)
        }
    }

    private func requireActive(_ generation: UInt64) throws {
        guard operation == generation, !Task.isCancelled,
              UIApplication.shared.applicationState == .active else { throw Failure.inactive }
    }

    private func activate(category: AVAudioSession.Category, mode: AVAudioSession.Mode,
                          options: AVAudioSession.CategoryOptions) throws {
        guard previousSettings == nil else { throw Failure.playback }
        previousSettings = SessionSettings(category: audioSession.category, mode: audioSession.mode,
                                           options: audioSession.categoryOptions)
        try audioSession.setCategory(category, mode: mode, options: options)
        try audioSession.setActive(true)
        sessionActivated = true
    }

    @discardableResult
    private func releaseSession() -> Bool {
        var released = true
        if selectedHeadsetID != nil {
            do { try audioSession.setPreferredInput(nil) } catch { released = false }
            selectedHeadsetID = nil
        }
        if sessionActivated {
            do {
                try audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
                sessionActivated = false
            } catch { released = false }
        }
        if !sessionActivated, let previousSettings {
            do {
                try audioSession.setCategory(previousSettings.category, mode: previousSettings.mode,
                                             options: previousSettings.options)
                self.previousSettings = nil
            } catch { released = false }
        }
        return released && !sessionActivated && previousSettings == nil
    }

    private func finishRecording(success: Bool) {
        let inputWasValid = hasHeadsetInput
        operation &+= 1
        clockTask?.cancel()
        clockTask = nil
        let capture = recorder
        recorder = nil
        capture?.delegate = nil
        capture?.stop()
        isRecording = false
        isBusy = false
        do {
            guard success else { throw Failure.recording }
            guard inputWasValid else { throw Failure.recording }
            let directory = try storageDirectory(create: true)
            let pending = try LatestClipStore.managedURL(filename: LatestClipStore.pendingFilename, directory: directory)
            let completed = try AVAudioPlayer(contentsOf: pending)
            guard AudioRoutePolicy.validRecordingDuration(completed.duration) else { throw Failure.duration }
            let values = try pending.resourceValues(forKeys: [.fileSizeKey])
            guard (values.fileSize ?? 0) > 0 else { throw Failure.recording }
            try protect(pending)
            try LatestClipStore.commitPending(directory: directory)
            reloadSavedClip()
            status = "Latest clip saved locally. It replaces the previous saved clip."
        } catch {
            do {
                try removePending()
                status = (error as? Failure)?.message ?? Failure.recording.message
            } catch {
                status = "The unfinished capture could not be removed. The previous saved clip was kept."
            }
        }
        if !releaseSession() { status = "Capture stopped, but audio-session cleanup needs another attempt before Voice." }
        refresh()
    }

    private func cancelActiveAudio(message: String) {
        operation &+= 1
        clockTask?.cancel()
        clockTask = nil
        recorder?.delegate = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        stopPlayback()
        isBusy = false
        var pendingRemoved = true
        do { try removePending() } catch { pendingRemoved = false }
        let cleaned = releaseSession()
        if !pendingRemoved {
            status = "Capture stopped, but its unfinished local file could not be removed."
        } else {
            status = cleaned ? message : "Audio stopped; session cleanup needs another attempt before Voice."
        }
        refresh()
    }

    private func fail(_ error: any Error) {
        let message = (error as? Failure)?.message ?? "Audio operation failed. The previous saved clip was kept."
        cancelActiveAudio(message: message)
    }

    private func stopPlayback() {
        player?.delegate = nil
        player?.stop()
        player = nil
        playbackRequiresBluetooth = false
        isPlaying = false
        clockTask?.cancel()
        clockTask = nil
    }

    private func routeChanged(reason: UInt?) {
        refresh()
        if isRecording && !hasHeadsetInput {
            cancelActiveAudio(message: "Bluetooth microphone input was lost. The unfinished capture was discarded.")
        } else if isPlaying && playbackRequiresBluetooth && !hasBluetoothOutput {
            cancelActiveAudio(message: "Bluetooth audio output was lost. Saved-clip playback stopped.")
        } else if isPlaying && reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
            cancelActiveAudio(message: "Playback stopped because an audio device disconnected.")
        }
    }

    private func startClock() {
        clockTask?.cancel()
        let generation = operation
        elapsed = 0
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.operation == generation else { return }
                self.elapsed = min(self.recorder?.currentTime ?? self.player?.currentTime ?? 0,
                                   AudioRoutePolicy.maximumRecordingDuration)
                if self.isRecording && self.elapsed >= AudioRoutePolicy.maximumRecordingDuration - 0.25 {
                    self.stopRecording()
                    return
                }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    private func storageDirectory(create: Bool) throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw Failure.storage
        }
        let proposed = support.appendingPathComponent("NoraGlassNativeAudio", isDirectory: true)
        if let values = try? proposed.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            throw Failure.storage
        }
        var directory = proposed.resolvingSymlinksInPath()
        if create {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.complete])
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: directory.path)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        return directory
    }

    private func protect(_ file: URL) throws {
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
        var target = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
    }

    private func removePending() throws {
        let directory = try storageDirectory(create: false)
        let file = try LatestClipStore.managedURL(filename: LatestClipStore.pendingFilename, directory: directory)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }

    private func reloadSavedClip() {
        do {
            let directory = try storageDirectory(create: false)
            let file = try LatestClipStore.managedURL(filename: LatestClipStore.latestFilename, directory: directory)
            hasRecording = FileManager.default.fileExists(atPath: file.path)
            if hasRecording {
                let saved = try AVAudioPlayer(contentsOf: file)
                recordingDurationText = AudioRoutePolicy.durationText(saved.duration)
            } else { recordingDurationText = "No saved clip" }
        } catch { recordingDurationText = "Saved clip unavailable" }
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let identifier = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, let active = self.recorder, ObjectIdentifier(active) == identifier, self.isRecording else { return }
            self.finishRecording(success: flag)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        let identifier = ObjectIdentifier(recorder)
        Task { @MainActor [weak self] in
            guard let self, let active = self.recorder, ObjectIdentifier(active) == identifier else { return }
            self.cancelActiveAudio(message: "Recording stopped after an encoding failure. The previous saved clip was kept.")
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identifier = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let active = self.player, ObjectIdentifier(active) == identifier else { return }
            self.stopPlayback()
            let released = self.releaseSession()
            self.refresh()
            self.status = released ? (flag ? "Playback finished. Confirm where you heard it." : "Playback stopped before completion.")
                : "Playback stopped; audio-session cleanup needs another attempt before Voice."
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let identifier = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, let active = self.player, ObjectIdentifier(active) == identifier else { return }
            self.cancelActiveAudio(message: "Playback stopped because the clip could not be decoded.")
        }
    }

    private static func kind(_ port: AVAudioSession.Port) -> AudioPortKind {
        switch port {
        case .bluetoothHFP: .bluetoothHFP
        case .bluetoothA2DP: .bluetoothA2DP
        case .bluetoothLE: .bluetoothLE
        case .builtInMic, .builtInSpeaker, .builtInReceiver: .builtIn
        case .headphones, .headsetMic, .lineIn, .lineOut: .wired
        case .airPlay: .airPlay
        case .usbAudio: .usb
        default: .other
        }
    }

    private static func testSound() -> Data {
        let sampleRate = 22050
        let count = sampleRate / 2
        var samples = Data(capacity: count * 2)
        for index in 0..<count {
            let fade = min(1.0, min(Double(index) / 220, Double(count - 1 - index) / 220))
            var value = Int16(sin(2 * .pi * 440 * Double(index) / Double(sampleRate)) * 3276 * fade).littleEndian
            withUnsafeBytes(of: &value) { samples.append(contentsOf: $0) }
        }
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        append(UInt32(samples.count + 36))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2))
        append(UInt16(2)); append(UInt16(16))
        data.append(Data("data".utf8)); append(UInt32(samples.count))
        data.append(samples)
        return data
    }
}
