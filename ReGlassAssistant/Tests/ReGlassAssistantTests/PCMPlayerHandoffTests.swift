import Foundation
import XCTest
@testable import ReGlassAssistant

final class PCMPlayerHandoffTests: XCTestCase {
    /// Factories and backends are sentinels, not live AV objects. Tests exercise PCMPlayer's actual async lifecycle
    /// and require zero backend creations for paths that have no permitted audio.
    func testSuspendedPlayerRejectsEvenAnEmptyStream() async {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        player.suspend()
        do {
            _ = try await player.play(Self.empty())
            XCTFail("A suspended player accepted a new playback request")
        } catch is CancellationError {
            // The external audio owner keeps the session.
        } catch {
            XCTFail("Expected cancellation before any engine work, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 0)
    }

    func testStopDuringFirstAudioCallbackInvalidatesPendingStartup() async {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        do {
            _ = try await player.play(Self.oneChunk(), beforeFirstAudio: { player.stop() })
            XCTFail("A stale first-audio callback restarted a stopped player")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected generation cancellation before engine work, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 0)
    }

    func testSuspendDuringFirstAudioCallbackInvalidatesPendingStartup() async {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        do {
            _ = try await player.play(Self.oneChunk(), beforeFirstAudio: { player.suspend() })
            XCTFail("A stale callback started audio after the external handoff")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected suspension before engine work, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 0)
    }

    func testExplicitResumeAllowsNewPlayback() async throws {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        player.stop()
        player.suspend()
        player.stop()
        player.resume()
        let elapsed = try await player.play(Self.empty())
        XCTAssertEqual(elapsed, 0)
        XCTAssertEqual(probe.creationCount, 0)
        XCTAssertNil(probe.createdBackend)
    }

    func testResumeDoesNotReviveTheCallbackFromBeforeSuspension() async {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        do {
            _ = try await player.play(Self.oneChunk(), beforeFirstAudio: {
                player.suspend()
                player.resume()
            })
            XCTFail("Resuming revived the previous generation's callback")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected stale-generation cancellation, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 0)
    }

    func testCancellationDuringFirstAudioCallbackDoesNotCreateBackend() async {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        let audio = Self.oneChunk()
        let playback = Task {
            try await player.play(audio, beforeFirstAudio: {
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        do {
            _ = try await playback.value
            XCTFail("A canceled callback created a playback backend")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected task cancellation, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 0)
    }

    func testAcceptedNonemptyChunksCreateOneBackendAfterTheCallback() async throws {
        let probe = BackendProbe()
        let player = PCMPlayer(makeBackend: { try probe.make() })
        player.suspend()
        player.resume()
        let chunks: [[Int16]] = [[1, -2, 3, -4], [100, -200, 300, -400]]
        let audio = AsyncThrowingStream<[Int16], Error> { continuation in
            continuation.yield([])
            chunks.forEach { continuation.yield($0) }
            continuation.finish()
        }
        let elapsed = try await player.play(audio, beforeFirstAudio: { probe.firstAudio() })
        XCTAssertEqual(probe.creationCount, 1)
        XCTAssertEqual(probe.firstAudioCount, 1)
        XCTAssertTrue(probe.callbackPrecededCreation)
        let backend = try XCTUnwrap(probe.createdBackend)
        XCTAssertEqual(backend.chunks, chunks)
        XCTAssertEqual(backend.stopCount, 1)
        XCTAssertEqual(elapsed, 8.0 / 24_000, accuracy: 0.000_000_001)
    }

    func testFactoryFailurePropagatesWithoutCreatingBackend() async {
        let probe = BackendProbe(failFactory: true)
        let player = PCMPlayer(makeBackend: { try probe.make() })
        do {
            _ = try await player.play(Self.oneChunk())
            XCTFail("The factory failure disappeared")
        } catch BackendFailure.factory {
        } catch {
            XCTFail("Expected the factory error, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 1)
        XCTAssertNil(probe.createdBackend)
    }

    func testBackendFailurePropagatesAndStopsTheCreatedBackend() async throws {
        let probe = BackendProbe(failEnqueue: true)
        let player = PCMPlayer(makeBackend: { try probe.make() })
        do {
            _ = try await player.play(Self.oneChunk())
            XCTFail("The playback startup failure disappeared")
        } catch BackendFailure.enqueue {
        } catch {
            XCTFail("Expected the backend error, got \(type(of: error))")
        }
        XCTAssertEqual(probe.creationCount, 1)
        XCTAssertEqual(try XCTUnwrap(probe.createdBackend).stopCount, 1)
    }

    private static func empty() -> AsyncThrowingStream<[Int16], Error> {
        AsyncThrowingStream { $0.finish() }
    }

    private static func oneChunk() -> AsyncThrowingStream<[Int16], Error> {
        AsyncThrowingStream {
            $0.yield([0, 0, 0, 0])
            $0.finish()
        }
    }
}

private enum BackendFailure: Error { case factory, enqueue }

private final class BackendProbe: @unchecked Sendable {
    private let lock = NSLock()
    private let failFactory: Bool
    private let failEnqueue: Bool
    private var creations = 0
    private var firstAudios = 0
    private var created: SentinelPlaybackBackend?
    private var ordered = false

    init(failFactory: Bool = false, failEnqueue: Bool = false) {
        self.failFactory = failFactory
        self.failEnqueue = failEnqueue
    }

    var creationCount: Int { lock.withLock { creations } }
    var firstAudioCount: Int { lock.withLock { firstAudios } }
    var createdBackend: SentinelPlaybackBackend? { lock.withLock { created } }
    var callbackPrecededCreation: Bool { lock.withLock { ordered } }

    func firstAudio() { lock.withLock { firstAudios += 1 } }

    func make() throws -> any PCMPlaybackBackend {
        try lock.withLock {
            creations += 1
            ordered = firstAudios == 1
            if failFactory { throw BackendFailure.factory }
            let backend = SentinelPlaybackBackend(failEnqueue: failEnqueue)
            created = backend
            return backend
        }
    }
}

private final class SentinelPlaybackBackend: PCMPlaybackBackend, @unchecked Sendable {
    private let lock = NSLock()
    private let failEnqueue: Bool
    private var received: [[Int16]] = []
    private var stops = 0

    init(failEnqueue: Bool) { self.failEnqueue = failEnqueue }
    var chunks: [[Int16]] { lock.withLock { received } }
    var stopCount: Int { lock.withLock { stops } }

    func enqueue(_ samples: [Int16], played: @escaping @Sendable () -> Void) throws -> Bool {
        lock.withLock { received.append(samples) }
        if failEnqueue { throw BackendFailure.enqueue }
        played() // Deliberately synchronous: accounting must happen before a completion can arrive.
        return true
    }

    func stop() { lock.withLock { stops += 1 } }
}
