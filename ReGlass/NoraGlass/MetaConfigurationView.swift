import ReGlassKit
import SwiftUI
import UniformTypeIdentifiers

/// A private, explicit import. Never renders credentials or logs file names, paths, or decoding errors.
struct MetaConfigurationView: View {
    @ObservedObject private var glasses = GlassesController.shared
    @State private var importing = false
    @State private var removing = false
    @State private var imported = MetaClient.hasImportedConfiguration
    @State private var message: String?

    private var busy: Bool { glasses.showingSetup || glasses.accountStatus == .signingIn
        || glasses.wakeWord.isBusy || glasses.firmwareUpdate.isRunning }

    var body: some View {
        Form {
            Section("Private Meta setup") {
                Label(imported ? "Private configuration imported" : "No private configuration imported",
                      systemImage: imported ? "lock.shield" : "doc.badge.plus")
                Text("ChatGPT Voice's on-screen shortcut test needs no Meta configuration. Connecting through ReGlass requires your own Meta client configuration and a separate ownership handover.")
                Text("On your Windows computer, run the extraction helper on your own verified Meta AI Android app with --runtime-config nora-meta-config.json. Transfer that private file directly to this iPhone, then import it here. Never place it in GitHub, shared folders, logs, or chat.")
                    .font(.footnote)
                Button("Import Private Configuration") { importing = true }
                    .disabled(busy)
                if imported {
                    Button("Remove Imported Configuration", role: .destructive) { removing = true }
                        .disabled(busy)
                }
            }
            Section {
                Text("Import only data from your own verified copy of Meta AI. The app validates its format, not its provenance. Imported data stays encrypted on this device with a Keychain key and is excluded from backup. Importing does not sign in or change ownership. Delete the transferred JSON from Files and Recently Deleted after a successful import; the app cannot delete that external copy for you.")
                    .font(.footnote)
                if busy { Text("Finish the current setup or glasses operation before changing configuration.") }
                if let message { Text(message).accessibilityAddTraits(.updatesFrequently) }
            }
        }
        .navigationTitle("Meta Configuration")
        .privacySensitive()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                guard !busy else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard values.isRegularFile == true, let size = values.fileSize, size <= 4 * 1024 * 1024 else {
                        throw MetaConfigurationError.invalidFile
                    }
                    try MetaClient.importConfiguration(Data(contentsOf: url))
                    imported = true
                    message = "Imported. You can now return to setup and sign in with your own Meta account. Ownership changes require a separate confirmation."
                } catch {
                    message = (error as? MetaConfigurationError)?.errorDescription ?? "The private file couldn't be read. Choose the local extraction helper's JSON file and try again."
                }
            case .failure:
                message = "No configuration was imported."
            }
        }
        .confirmationDialog("Remove imported Meta configuration?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Imported Configuration", role: .destructive) {
                guard !busy else { return }
                do {
                    try MetaClient.removeImportedConfiguration()
                    imported = false
                    message = "Imported configuration removed. Existing account sign-in and the glasses' owner key remain on this device."
                } catch { message = "The private configuration couldn't be removed. Unlock this iPhone and try again." }
            }
        } message: {
            Text("This does not sign out, forget your glasses, or restore Meta AI ownership.")
        }
    }
}
