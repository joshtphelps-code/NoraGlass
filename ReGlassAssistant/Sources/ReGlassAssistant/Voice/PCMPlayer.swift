@preconcurrency import AVFoundation
import Foundation

/// Plays a reply (24 kHz mono Int16 PCM) through the iPhone's current audio route: its speaker, the glasses when
/// they're connected as headphones, or the car. The app owns the audio session (category, ducking); this only plays.
public final class PCMPlayer: @unchecked Sendable {
    typealias BackendFactory = @Sendable () throws -> any PCMPlaybackBackend

    private let makeBackend: BackendFactory
    private var backend: (any PCMPlaybackBackend)?
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var suspended = false

    public convenience init() {
        self.init(makeBackend: { AudioEnginePlaybackBackend() })
    }

    /// An injected backend keeps handoff tests independent of simulator audio services. The factory stays dormant
    /// until a nonempty chunk has passed the first-audio callback and all current playback guards.
    init(makeBackend: @escaping BackendFactory) {
        self.makeBackend = makeBackend
    }

    /// Plays `audio` to the end and returns the seconds played. `beforeFirstAudio` is awaited when the first samples
    /// arrive, before the engine starts (the moment to set up the session and dip other audio). Throws if the stream
    /// fails; cancelling stops playback at once.
    @discardableResult
    public func play(_ audio: AsyncThrowingStream<[Int16], Error>,
                     beforeFirstAudio: @escaping @Sendable () async -> Void = {}) async throws -> TimeInterval {
        let token = try lock.withLock { () throws -> UInt64 in
            guard !suspended else { throw CancellationError() }
            return generation
        }
        let tracker = PlaybackTracker()
        var samples = 0
        var longest = 0
        var preparedFirstAudio = false
        do {
            try await withTaskCancellationHandler {
                for try await chunk in audio {
                    try Task.checkCancellation()
                    guard !chunk.isEmpty else { continue }
                    if !preparedFirstAudio {
                        await beforeFirstAudio()
                        preparedFirstAudio = true
                    }
                    try Task.checkCancellation()
                    // Validates again after the await and creates no audio objects for blocked or stale callbacks.
                    guard try enqueue(chunk, token: token, tracker: tracker) else { continue }
                    samples += chunk.count
                    longest = max(longest, chunk.count)
                }
                // A route change (the car switched off) can stop the engine with buffers still scheduled. If they
                // never report played, the wait ends once nothing has played for longer than the longest buffer.
                let limit = PCM.replySeconds(longest) + 2
                let watchdog = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(500))
                        if tracker.idle(for: limit) { return tracker.cancel() }
                    }
                }
                await tracker.drained()
                watchdog.cancel()
            } onCancel: { [weak self] in
                self?.halt(token)
                tracker.cancel()
            }
        } catch {
            halt(token)
            throw error
        }
        try Task.checkCancellation()
        halt(token)
        return PCM.replySeconds(samples)
    }

    /// Stops playback now.
    public func stop() {
        lock.withLock {
            generation &+= 1
            backend?.stop()
        }
    }

    /// A handoff rejects both delayed chunks from existing streams and new playback until explicitly resumed.
    public func suspend() {
        lock.withLock {
            suspended = true
            generation &+= 1
            backend?.stop()
        }
    }

    public func resume() { lock.withLock { suspended = false } }

    private func enqueue(_ samples: [Int16], token: UInt64, tracker: PlaybackTracker) throws -> Bool {
        try lock.withLock {
            guard !suspended, generation == token else { throw CancellationError() }
            try Task.checkCancellation()
            let output: any PCMPlaybackBackend
            if let backend {
                output = backend
            } else {
                let made = try makeBackend()
                backend = made
                output = made
            }
            try Task.checkCancellation()
            // Completion can be synchronous for a test backend, so account before handing it a buffer.
            tracker.scheduled()
            do {
                let accepted = try output.enqueue(samples, played: { tracker.played() })
                if !accepted { tracker.played() }
                return accepted
            } catch {
                tracker.played()
                throw error
            }
        }
    }

    private func halt(_ token: UInt64) {
        lock.withLock {
            guard generation == token else { return }
            backend?.stop()
        }
    }
}

/// Called only while PCMPlayer holds its playback lock. No live engine is required for deterministic guard tests.
protocol PCMPlaybackBackend: AnyObject, Sendable {
    /// Returns false when no buffer could be prepared. On acceptance, `played` runs after the buffer is heard.
    func enqueue(_ samples: [Int16], played: @escaping @Sendable () -> Void) throws -> Bool
    func stop()
}

/// The real backend is allocated lazily, once the app actually has permitted audio to play.
private final class AudioEnginePlaybackBackend: PCMPlaybackBackend, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: PCM.replyRate, channels: 1)!

    init() {
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func enqueue(_ samples: [Int16], played: @escaping @Sendable () -> Void) throws -> Bool {
        guard let buffer = floatBuffer(samples) else { return false }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        if !node.isPlaying { node.play() }
        node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in played() }
        return true
    }

    func stop() {
        node.stop()
        engine.stop()
    }

    private func floatBuffer(_ samples: [Int16]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for i in 0..<samples.count { channel[i] = Float(samples[i]) / 32768 }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// Counts scheduled and played buffers; `drained` returns once everything scheduled has been heard.
private final class PlaybackTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = 0
    private var waiter: CheckedContinuation<Void, Never>?
    private var cancelled = false
    /// The last buffer scheduled or played.
    private var progress = Date()

    func scheduled() {
        lock.withLock {
            pending += 1
            progress = Date()
        }
    }

    /// Buffers are waiting and none has been scheduled or played for `seconds`.
    func idle(for seconds: TimeInterval) -> Bool {
        lock.withLock { pending > 0 && Date().timeIntervalSince(progress) > seconds }
    }

    func played() {
        let resume: CheckedContinuation<Void, Never>? = lock.withLock {
            pending = max(0, pending - 1)
            progress = Date()
            guard pending == 0, let waiter else { return nil }
            self.waiter = nil
            return waiter
        }
        resume?.resume()
    }

    func cancel() {
        let resume: CheckedContinuation<Void, Never>? = lock.withLock {
            cancelled = true
            defer { waiter = nil }
            return waiter
        }
        resume?.resume()
    }

    func drained() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let now: Bool = lock.withLock {
                if pending == 0 || cancelled { return true }
                waiter = continuation
                return false
            }
            if now { continuation.resume() }
        }
    }
}
