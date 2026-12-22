import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum AudioPortKind: Sendable, Equatable {
    case bluetoothHFP, bluetoothA2DP, bluetoothLE, builtIn, wired, airPlay, usb, other

    public var label: String {
        switch self {
        case .bluetoothHFP: "Bluetooth call audio (HFP)"
        case .bluetoothA2DP: "Bluetooth stereo audio (A2DP)"
        case .bluetoothLE: "Bluetooth LE audio"
        case .builtIn: "Built-in phone audio"
        case .wired: "Wired audio"
        case .airPlay: "AirPlay"
        case .usb: "USB audio"
        case .other: "Other audio route"
        }
    }
}

public enum AudioRoutePolicy {
    public static let maximumRecordingDuration: TimeInterval = 300

    public static func permitsHeadsetRecording(inputs: [AudioPortKind]) -> Bool {
        inputs == [.bluetoothHFP]
    }

    public static func bluetoothInputCount(availableInputs: [AudioPortKind]) -> Int {
        availableInputs.filter { $0 == .bluetoothHFP }.count
    }

    public static func matchesSelectedHeadset(inputs: [AudioPortKind], selectedID: String?, routeIDs: [String]) -> Bool {
        guard permitsHeadsetRecording(inputs: inputs), let selectedID, !selectedID.isEmpty else { return false }
        return routeIDs == [selectedID]
    }

    public static func validRecordingDuration(_ duration: TimeInterval) -> Bool {
        duration.isFinite && duration > 0 && duration <= maximumRecordingDuration
    }

    public static func summary(_ ports: [AudioPortKind]) -> String {
        var labels: [String] = []
        for port in ports where !labels.contains(port.label) { labels.append(port.label) }
        return labels.isEmpty ? "No route reported" : labels.joined(separator: ", ")
    }

    public static func durationText(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration >= 0, duration <= maximumRecordingDuration else { return "Unavailable" }
        let seconds = Int(duration)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

public enum LatestClipStore {
    public static let latestFilename = "latest-headset.m4a"
    public static let pendingFilename = "pending-headset.m4a"

    public enum Failure: Error { case invalidPath, commitFailed }

    public static func managedURL(filename: String, directory: URL) throws -> URL {
        guard [latestFilename, pendingFilename].contains(filename), directory.isFileURL else {
            throw Failure.invalidPath
        }
        let root = directory.standardizedFileURL
        let file = root.appendingPathComponent(filename, isDirectory: false)
        guard root.resolvingSymlinksInPath() == root,
              file.resolvingSymlinksInPath().deletingLastPathComponent() == root else {
            throw Failure.invalidPath
        }
        if let values = try? file.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            throw Failure.invalidPath
        }
        return file
    }

    public static func commitPending(directory: URL) throws {
        try commitPending(directory: directory) { pending, latest in
            #if canImport(Darwin) || canImport(Glibc)
            let result = pending.withUnsafeFileSystemRepresentation { source in
                latest.withUnsafeFileSystemRepresentation { destination in
                    guard let source, let destination else { return Int32(-1) }
                    return rename(source, destination)
                }
            }
            guard result == 0 else { throw Failure.commitFailed }
            #else
            throw Failure.commitFailed
            #endif
        }
    }

    // The same-directory rename is atomic: a failing replacement never deletes the saved clip first.
    static func commitPending(directory: URL, atomicReplace: (URL, URL) throws -> Void) throws {
        let pending = try managedURL(filename: pendingFilename, directory: directory)
        let latest = try managedURL(filename: latestFilename, directory: directory)
        guard let values = try? pending.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.invalidPath }
        try atomicReplace(pending, latest)
    }
}
