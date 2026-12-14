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
    @Published private(set) var usbImportFolderReady = false
    @Published private(set) var usbImportFolderProblem: String?
    private var observers: [NSObjectProtocol] = []
    private static let stagedConfigurationName = "nora-meta-config.json"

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
        prepareUSBImportFolder()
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

    /// Documents is used only for owner-managed USB staging. No file contents, paths or names are exposed in status.
    /// Exclusion is an OS backup preference, not a guarantee; repeat it after transfers and before importing.
    func prepareUSBImportFolder() {
        guard Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool == true,
              Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool == true else {
            if usbImportFolderReady { usbImportFolderReady = false }
            let message = "This app build isn't enabled for USB file import. Install the latest NoraGlass update."
            if usbImportFolderProblem != message { usbImportFolderProblem = message }
            return
        }
        do {
            let manager = FileManager.default
            let directory = try manager.url(for: .documentDirectory, in: .userDomainMask,
                                            appropriateFor: nil, create: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.protectStagingItem(directory)
            // Only the explicitly named staging file is touched. Other Documents and provider files are unchanged.
            let staged = directory.appendingPathComponent(Self.stagedConfigurationName)
            if manager.fileExists(atPath: staged.path) {
                let values = try staged.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw USBImportPreparation.unavailable
                }
                try Self.protectStagingItem(staged)
            }
            if !usbImportFolderReady { usbImportFolderReady = true }
            if usbImportFolderProblem != nil { usbImportFolderProblem = nil }
        } catch {
            if usbImportFolderReady { usbImportFolderReady = false }
            let message = "The USB import folder isn't ready. Keep this iPhone unlocked and try preparing it again before copying the private file."
            if usbImportFolderProblem != message { usbImportFolderProblem = message }
        }
    }

    private static func protectStagingItem(_ item: URL) throws {
        let manager = FileManager.default
        try manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: item.path)
        var protectedItem = item
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try protectedItem.setResourceValues(values)
        // Read back through a fresh URL rather than trusting cached resource values.
        let check = URL(fileURLWithPath: item.path)
        let excluded = try check.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        let attributes = try manager.attributesOfItem(atPath: item.path)
        let protection = (attributes[.protectionKey] as? FileProtectionType)?.rawValue
            ?? (attributes[.protectionKey] as? String)
        guard excluded == true, protection == FileProtectionType.complete.rawValue else {
            throw USBImportPreparation.unavailable
        }
    }

    private enum USBImportPreparation: Error { case unavailable }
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
            Section("Private USB transfer") {
                Label(configuration.usbImportFolderReady ? "USB import folder prepared" : "USB import folder not ready",
                      systemImage: configuration.usbImportFolderReady ? "checkmark.shield" : "exclamationmark.triangle")
                Text("Before copying the private setup file over USB, open NoraGlass and confirm the folder is prepared. Then copy the file into NoraGlass's shared files and import it using the button above.")
                    .font(.footnote)
                Text("Preparation marks this folder to stay out of backups and protects it while the iPhone is locked. Backup exclusion is a system preference, not a guarantee. Other Files locations are outside this preparation.")
                    .font(.footnote)
                if let problem = configuration.usbImportFolderProblem {
                    Text(problem).foregroundStyle(.orange)
                }
                Button("Prepare USB Import Folder") { configuration.prepareUSBImportFolder() }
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
                configuration.prepareUSBImportFolder()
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
