import Foundation
import XCTest
@testable import ReGlassAssistant

final class PCMPlayerHandoffTests: XCTestCase {
    /// No sample reaches an audio engine in these tests. Handoff must reject playback before engine startup.
    func testSuspendedPlayerRejectsEvenAnEmptyStream() async {
        let player = PCMPlayer()
        player.suspend()
        do {
            _ = try await player.play(Self.empty())
            XCTFail("A suspended player accepted a new playback request")
        } catch is CancellationError {
            // The external audio owner keeps the session.
        } catch {
            XCTFail("Expected cancellation before any engine work, got \(type(of: error))")
        }
    }

    func testStopDuringFirstAudioCallbackInvalidatesPendingStartup() async {
        let player = PCMPlayer()
        do {
            _ = try await player.play(Self.oneChunk(), beforeFirstAudio: { player.stop() })
            XCTFail("A stale first-audio callback restarted a stopped player")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected generation cancellation before engine work, got \(type(of: error))")
        }
    }

    func testSuspendDuringFirstAudioCallbackInvalidatesPendingStartup() async {
        let player = PCMPlayer()
        do {
            _ = try await player.play(Self.oneChunk(), beforeFirstAudio: { player.suspend() })
            XCTFail("A stale callback started audio after the external handoff")
        } catch is CancellationError {
        } catch {
            XCTFail("Expected suspension before engine work, got \(type(of: error))")
        }
    }

    func testExplicitResumeAllowsNewPlayback() async throws {
        let player = PCMPlayer()
        player.suspend()
        player.resume()
        let elapsed = try await player.play(Self.empty())
        XCTAssertEqual(elapsed, 0)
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
