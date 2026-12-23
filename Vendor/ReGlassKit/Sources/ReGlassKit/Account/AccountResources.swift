import Foundation

/// Locates the optional sign-in data in the package's processed Resources directory.
enum AccountResources {
    static var bloksFunctionText: String? {
        if let imported = MetaRuntimeConfigurationStore.current { return imported.functionTable }
        guard let url = bloksFunctionMap else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static var bloksFunctionMap: URL? {
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: "bloks-functions", withExtension: "txt")
        #else
        // The standalone swiftc check has no generated package bundle.
        return Bundle.main.url(forResource: "bloks-functions", withExtension: "txt")
        #endif
    }
}
