import Foundation
import XCTest
@testable import NoraNativeCore

final class AudioRoutePolicyTests: XCTestCase {
    func testRecordingRequiresOneActualHFPInputWithoutPhoneFallback() {
        XCTAssertTrue(AudioRoutePolicy.permitsHeadsetRecording(inputs: [.bluetoothHFP]))
        let rejected: [[AudioPortKind]] = [[], [.builtIn], [.bluetoothA2DP], [.bluetoothLE],
                                         [.bluetoothHFP, .builtIn], [.bluetoothHFP, .bluetoothHFP]]
        for inputs in rejected {
            XCTAssertFalse(AudioRoutePolicy.permitsHeadsetRecording(inputs: inputs))
        }
        XCTAssertEqual(AudioRoutePolicy.bluetoothInputCount(availableInputs: [.builtIn, .bluetoothHFP]), 1)
        XCTAssertEqual(AudioRoutePolicy.bluetoothInputCount(availableInputs: [.bluetoothHFP, .bluetoothHFP]), 2)
    }

    func testDifferentBluetoothHeadsetNeverSatisfiesSelectedInput() {
        XCTAssertTrue(AudioRoutePolicy.matchesSelectedHeadset(inputs: [.bluetoothHFP], selectedID: "selected", routeIDs: ["selected"]))
        XCTAssertFalse(AudioRoutePolicy.matchesSelectedHeadset(inputs: [.bluetoothHFP], selectedID: "selected", routeIDs: ["different"]))
        XCTAssertFalse(AudioRoutePolicy.matchesSelectedHeadset(inputs: [.builtIn], selectedID: "selected", routeIDs: ["selected"]))
        XCTAssertFalse(AudioRoutePolicy.matchesSelectedHeadset(inputs: [.bluetoothHFP], selectedID: nil, routeIDs: ["selected"]))
    }

    func testDurationRejectsInvalidOrOverLimitClips() {
        XCTAssertTrue(AudioRoutePolicy.validRecordingDuration(0.1))
        XCTAssertTrue(AudioRoutePolicy.validRecordingDuration(300))
        for duration in [0, -1, 300.01, Double.infinity, Double.nan] {
            XCTAssertFalse(AudioRoutePolicy.validRecordingDuration(duration))
        }
        XCTAssertEqual(AudioRoutePolicy.durationText(65), "1:05")
    }

    func testFailedAtomicCommitPreservesExistingClipAndPendingFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.resolvingSymlinksInPath()
        let latest = try LatestClipStore.managedURL(filename: LatestClipStore.latestFilename, directory: root)
        let pending = try LatestClipStore.managedURL(filename: LatestClipStore.pendingFilename, directory: root)
        try Data("saved".utf8).write(to: latest)
        try Data("new".utf8).write(to: pending)
        XCTAssertThrowsError(try LatestClipStore.commitPending(directory: root) { _, _ in
            throw LatestClipStore.Failure.commitFailed
        })
        XCTAssertEqual(try Data(contentsOf: latest), Data("saved".utf8))
        XCTAssertEqual(try Data(contentsOf: pending), Data("new".utf8))
        try LatestClipStore.commitPending(directory: root)
        XCTAssertEqual(try Data(contentsOf: latest), Data("new".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
    }

    func testFilenameAndSymlinkEscapeAreRefused() throws {
        let directory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        for name in ["../latest-headset.m4a", "/tmp/recording.m4a", "other.m4a", "latest-headset.m4a/child"] {
            XCTAssertThrowsError(try LatestClipStore.managedURL(filename: name, directory: directory))
        }
        let fixture = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = fixture.appendingPathComponent("clips", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let outside = fixture.appendingPathComponent("outside.m4a")
        try Data("outside".utf8).write(to: outside)
        let link = root.appendingPathComponent(LatestClipStore.latestFilename)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try LatestClipStore.managedURL(filename: LatestClipStore.latestFilename, directory: root))
        XCTAssertEqual(try Data(contentsOf: outside), Data("outside".utf8))
    }
}
