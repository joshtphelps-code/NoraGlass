import Foundation

public enum AppLinks {
    public static let callbackScheme = "noraglassnative"

    public static func isMetaCallback(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 8192,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == callbackScheme,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return false }
        let actions = (parts.queryItems ?? []).filter { $0.name == "metaWearablesAction" }
        // The SDK owns interpretation and authentication. Its public guide recognizes this query key
        // by presence; do not reject a flag-style callback before the SDK can validate it.
        return actions.count == 1
    }

    public static func shortcut(named name: String) -> URL? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256 else { return nil }
        var parts = URLComponents()
        parts.scheme = "shortcuts"
        parts.host = "run-shortcut"
        parts.queryItems = [URLQueryItem(name: "name", value: name)]
        return parts.url
    }
}
