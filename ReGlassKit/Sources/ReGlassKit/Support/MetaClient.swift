import Foundation

/// The static client tokens identify the client to Meta.
/// `FRL|` for the email-code sign-in, `AR|` for the token exchange, `HW|` for the ownership hand-over.
///
/// The app's build puts them in Info.plist as `ReGlassMetaHwToken`, `ReGlassMetaArToken`, `ReGlassMetaFrlToken`
/// (from its private Secrets.xcconfig). Never log or display them.
struct MetaClientCredentials: Sendable {
    let hardware: String
    let accountRecovery: String
    let firstRunLogin: String

    /// The tokens from Info.plist, or nil if any is missing.
    static var current: MetaClientCredentials? {
        if let imported = MetaRuntimeConfigurationStore.current {
            return MetaClientCredentials(hardware: imported.hardware, accountRecovery: imported.accountRecovery,
                                         firstRunLogin: imported.firstRunLogin)
        }
        guard let hardware = value("ReGlassMetaHwToken"),
              let accountRecovery = value("ReGlassMetaArToken"),
              let firstRunLogin = value("ReGlassMetaFrlToken") else { return nil }
        return MetaClientCredentials(hardware: hardware, accountRecovery: accountRecovery, firstRunLogin: firstRunLogin)
    }

    private static func value(_ key: String) -> String? {
        let text = (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // An xcconfig variable that was never defined reaches the plist unexpanded.
        return text.isEmpty || text.hasPrefix("$(") ? nil : text
    }
}

public enum MetaClient {
    /// Whether this build carries Meta's client tokens.
    public static var isConfigured: Bool { MetaClientCredentials.current != nil }

    /// The build-time problem to show before starting a sign-in conversation.
    public static var signInDataError: ReGlassError? { Functions.isAvailable ? nil : .missingSignInData }

    /// A locally imported configuration is encrypted with a device-only Keychain key. No network request is made.
    public static var hasImportedConfiguration: Bool { MetaRuntimeConfigurationStore.current != nil }

    /// Import only a private JSON file generated from the owner's own Meta AI app by the local extraction helper.
    /// Importing configuration does not sign in, connect to glasses, or transfer ownership.
    public static func importConfiguration(_ data: Data) throws {
        guard data.count <= MetaRuntimeConfiguration.maximumBytes,
              let configuration = try? JSONDecoder().decode(MetaRuntimeConfiguration.self, from: data),
              configuration.isValid else { throw MetaConfigurationError.invalidFile }
        do {
            try MetaRuntimeConfigurationStore.save(configuration)
            Functions.reload()
        } catch { throw MetaConfigurationError.storageUnavailable }
    }

    /// Removes imported client configuration only. Existing owner identity and Meta account sign-in are untouched.
    public static func removeImportedConfiguration() throws {
        do {
            try MetaRuntimeConfigurationStore.remove()
            Functions.reload()
        } catch { throw MetaConfigurationError.storageUnavailable }
    }
}

public enum MetaConfigurationError: LocalizedError {
    case invalidFile, storageUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidFile: return "This is not a valid private Meta configuration file. Use the local extraction helper's --runtime-config option."
        case .storageUnavailable: return "The private configuration couldn't be stored. Unlock this iPhone and try again."
        }
    }
}

/// This schema contains secrets. Never print, describe, or log an instance or an underlying decode error.
struct MetaRuntimeConfiguration: Codable, Sendable {
    static let maximumBytes = 4 * 1024 * 1024
    let version: Int
    let hardware: String
    let accountRecovery: String
    let firstRunLogin: String
    let functionTable: String

    var isValid: Bool {
        version == 1 && valid(hardware, prefix: "HW") && valid(accountRecovery, prefix: "AR")
            && valid(firstRunLogin, prefix: "FRL") && Functions.parse(functionTable) != nil
    }

    private func valid(_ token: String, prefix: String) -> Bool {
        token.utf8.count <= 64 && token.range(of: "\\A" + prefix + "\\|[0-9]{6,20}\\|[0-9a-fA-F]{32}\\z",
                                            options: .regularExpression) != nil
    }
}

enum MetaRuntimeConfigurationStore {
    private static let vault = Vault(purpose: "meta-runtime-configuration")
    private static let cache = Locked<MetaRuntimeConfiguration?>(nil)

    private static var url: URL {
        get throws { try ReGlassKitStorage.directory.appendingPathComponent("meta-runtime", isDirectory: true)
            .appendingPathComponent("configuration.sealed") }
    }

    static var current: MetaRuntimeConfiguration? {
        cache.withLock { cached in
            if let cached { return cached }
            // A locked Keychain is retried on the next request; it must not poison the cache until restart.
            guard let path = try? url, let bytes = try? vault.read(path),
                  bytes.count <= MetaRuntimeConfiguration.maximumBytes,
                  let loaded = try? JSONDecoder().decode(MetaRuntimeConfiguration.self, from: Data(bytes)),
                  loaded.isValid else { return nil }
            cached = loaded
            return loaded
        }
    }

    static func save(_ configuration: MetaRuntimeConfiguration) throws {
        let path = try url
        var directory = path.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        try vault.write(Array(JSONEncoder().encode(configuration)), to: path)
        cache.withLock { $0 = configuration }
    }

    static func remove() throws {
        let path = try url
        if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
        cache.withLock { $0 = nil }
    }
}
