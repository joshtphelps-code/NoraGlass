import ReGlassKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Non-secret readiness shared by setup screens. Importing refreshes every observer without restarting the app.
@MainActor
final class MetaConfigurationReadiness: ObservableObject {
    static let shared = MetaConfigurationReadiness()

    private struct Snapshot: Equatable {
        let canSignIn: Bool
        let hasImportedConfiguration: Bool
    }

    @Published private var snapshot: Snapshot
    private var observers: [NSObjectProtocol] = []

    var canSignIn: Bool { snapshot.canSignIn }
    var hasImportedConfiguration: Bool { snapshot.hasImportedConfiguration }
    static let setupMessage = "Import your private Meta configuration file to enable email sign-in. You can still use the ChatGPT Voice button below."

    private init() {
        snapshot = Self.readSnapshot()
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.protectedDataDidBecomeAvailableNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
    }

    func refresh() {
        let current = Self.readSnapshot()
        if snapshot != current { snapshot = current }
    }

    func importConfiguration(_ data: Data) throws {
        try MetaClient.importConfiguration(data)
        refresh()
    }

    func removeImportedConfiguration() throws {
        try MetaClient.removeImportedConfiguration()
        refresh()
    }

    private static func readSnapshot() -> Snapshot {
        Snapshot(canSignIn: MetaClient.isConfigured && MetaClient.signInDataError == nil,
                 hasImportedConfiguration: MetaClient.hasImportedConfiguration)
    }
}

/// A private, explicit import. Never renders credentials or logs file names, paths, or decoding errors.
struct MetaConfigurationView: View {
    @ObservedObject private var glasses = GlassesController.shared
    @ObservedObject private var wakeWordSets = WakeWordSets.shared
    @ObservedObject private var configuration = MetaConfigurationReadiness.shared
    @State private var importing = false
    @State private var removing = false
    @State private var message: String?

    private var busy: Bool {
        glasses.setupIsRunning || glasses.signIn != nil || glasses.accountStatus == .signingIn
            || glasses.wakeWord.isBusy || wakeWordSets.isBusy || glasses.firmwareUpdate.isRunning
            || glasses.firmwareUpdate.check == .checking
    }

    var body: some View {
        Form {
            Section("Private Meta setup") {
                Label(configuration.canSignIn ? "Ready for Meta sign-in" : "Private configuration needed",
                      systemImage: configuration.canSignIn ? "lock.shield" : "doc.badge.plus")
                Text("You can test the ChatGPT Voice button now. Connecting your glasses also needs your private Meta setup file and a separate ownership handover.")
                Text("Choose your private Meta setup file in Files. If you don't have it yet, prepare it on your computer using the NoraGlass setup guide, then transfer it privately to this iPhone.")
                    .font(.footnote)
                Button("Import Private Configuration") { importing = true }
                    .disabled(busy)
                if configuration.hasImportedConfiguration {
                    Button("Remove Imported Configuration", role: .destructive) { removing = true }
                        .disabled(busy)
                }
            }
            Section {
                Text("Import only data from your own verified copy of Meta AI. The app validates its format, not its provenance. Imported data stays encrypted on this device with a Keychain key and is excluded from backup. Importing does not sign in or change ownership. Delete the transferred JSON from Files and Recently Deleted after a successful import; the app cannot delete that external copy for you.")
                    .font(.footnote)
                if busy { Text("Finish the current sign-in or glasses operation before changing configuration.") }
                if let message { Text(message).accessibilityAddTraits(.updatesFrequently) }
            }
        }
        .navigationTitle("Meta Configuration")
        .privacySensitive()
        .onAppear { configuration.refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                guard !busy else {
                    message = "Finish the current sign-in or glasses operation, then import the file."
                    return
                }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true, let size = values.fileSize, size <= 4 * 1024 * 1024 else {
                        throw MetaConfigurationError.invalidFile
                    }
                    try configuration.importConfiguration(Data(contentsOf: url))
                    message = "Ready. Close this screen and tap Continue with Email when you want to sign in. Ownership changes require a separate confirmation."
                } catch {
                    message = (error as? MetaConfigurationError)?.errorDescription ?? "The file couldn't be opened. Choose your private Meta configuration file in Files and try again."
                }
            case .failure:
                message = "No configuration was imported."
            }
        }
        .confirmationDialog("Remove imported Meta configuration?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Imported Configuration", role: .destructive) {
                guard !busy else { return }
                do {
                    try configuration.removeImportedConfiguration()
                    message = "Imported configuration removed. Existing account sign-in and the glasses' owner key remain on this device."
                } catch { message = "The private configuration couldn't be removed. Unlock this iPhone and try again." }
            }
        } message: {
            Text("This does not sign out, forget your glasses, or restore Meta AI ownership.")
        }
    }
}

/// Directly reachable from a blocked sign-in screen, without navigating out of its setup flow.
struct MetaConfigurationSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MetaConfigurationView()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}
