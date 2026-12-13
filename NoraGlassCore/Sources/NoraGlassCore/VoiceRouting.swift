import Foundation

public enum VoiceMode: String, CaseIterable, Sendable {
    case shortcut, upstream
}

/// Event names describe upstream decoding, not verified compatibility with a particular pair of glasses.
public enum VoiceGesture: String, CaseIterable, Sendable {
    case actionButton, actionButtonLong, touchHold, assistantActivation
}

public enum VoiceAction: Equatable, Sendable {
    case shortcut, upstream, ignore
}

public enum VoiceRouting {
    public static func action(mode: VoiceMode, selected: VoiceGesture, received: VoiceGesture) -> VoiceAction {
        switch mode {
        case .upstream: return received == .assistantActivation ? .upstream : .ignore
        case .shortcut: return received == selected ? .shortcut : .ignore
        }
    }

    /// URLComponents keeps &, #, + and non-ASCII names in one query value rather than adding URL syntax.
    public static func shortcutURL(name: String) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else { return nil }
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "run-shortcut"
        components.queryItems = [URLQueryItem(name: "name", value: name)]
        // Some URL consumers apply form-style decoding, in which an unescaped + becomes a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

/// The caller supplies uptime from a monotonic clock. All accepted sources share one window.
public struct ActivationDebouncer: Sendable {
    public let interval: TimeInterval
    private var acceptedAt: TimeInterval?

    public init(interval: TimeInterval = 1.5) { self.interval = max(0, interval) }

    public mutating func accept(uptime: TimeInterval) -> Bool {
        guard uptime.isFinite, uptime >= 0 else { return false }
        if let acceptedAt, uptime - acceptedAt < interval { return false }
        acceptedAt = uptime
        return true
    }
}
