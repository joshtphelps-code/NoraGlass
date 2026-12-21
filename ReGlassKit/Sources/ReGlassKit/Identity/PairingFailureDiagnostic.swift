import Foundation

/// Only bounded numeric server error codes may leave a failed pairing response.
/// Never retain messages, trace IDs, tokens, receipts, headers or the response body.
struct PairingFailureDiagnostic: Decodable {
    static let maximumBytes = 64 * 1024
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

    private static func nonnegative(_ value: Int32?) -> Int32? {
        guard let value, value >= 0 else { return nil }
        return value
    }
}
