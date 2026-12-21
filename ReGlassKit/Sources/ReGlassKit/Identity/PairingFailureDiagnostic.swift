import Foundation

/// Only bounded numeric server error codes and a fixed body category may leave a failed pairing response.
/// Never retain messages, trace IDs, tokens, receipts, headers or the response body.
struct PairingFailureDiagnostic: Decodable {
    static let maximumBytes = 64 * 1024

    /// Body categories only. An error member's contents are never returned, even when its type is unexpected.
    enum ResponseKind: String, Sendable {
        case empty, oversize, nonJSON, jsonObjectError, jsonObject, jsonArray, jsonScalar
    }

    private let code: Int32?
    private let subcode: Int32?

    private enum RootKeys: String, CodingKey { case error }
    private enum ErrorKeys: String, CodingKey { case code, error_subcode }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: RootKeys.self)
        let error = try root.nestedContainer(keyedBy: ErrorKeys.self, forKey: .error)
        // Decode independently: an invalid field must not hide the other valid field.
        code = Self.nonnegative(try? error.decode(Int32.self, forKey: .code))
        subcode = Self.nonnegative(try? error.decode(Int32.self, forKey: .error_subcode))
    }

    static func suffix(for data: Data) -> String {
        guard data.count <= maximumBytes,
              let diagnostic = try? JSONDecoder().decode(Self.self, from: data) else { return "" }
        var result = ""
        if let code = diagnostic.code { result += " metaCode=\(code)" }
        if let subcode = diagnostic.subcode { result += " metaSubcode=\(subcode)" }
        return result
    }

    /// Keep the numeric prefix unchanged for existing readers, followed by one fixed, bounded body category.
    static func failureSuffix(for data: Data) -> String {
        suffix(for: data) + " responseKind=" + responseKind(for: data).rawValue
    }

    static func responseKind(for data: Data) -> ResponseKind {
        guard !data.isEmpty else { return .empty }
        guard data.count <= maximumBytes else { return .oversize }
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return .nonJSON
        }
        if let object = value as? [String: Any] {
            return object.keys.contains("error") ? .jsonObjectError : .jsonObject
        }
        if value is [Any] { return .jsonArray }
        return .jsonScalar
    }

    private static func nonnegative(_ value: Int32?) -> Int32? {
        guard let value, value >= 0 else { return nil }
        return value
    }
}
