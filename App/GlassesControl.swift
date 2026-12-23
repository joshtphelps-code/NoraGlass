import Combine
import Foundation
import ReGlassKit
import UIKit

struct GlassesControlDevice: Identifiable, Equatable {
    let id: Int
    let label: String
    let paired: Bool
}

/// Uses only the unchanged library's normal enrollment and connection facades.
@MainActor
final class GlassesControl: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var isBusy = false
    @Published private(set) var isScanning = false
    @Published private(set) var isConnected = false
    @Published private(set) var assistantAvailable = false
    @Published private(set) var configurationReady = false
    @Published private(set) var configurationImported = false
    @Published private(set) var accountText = "Not checked"
    @Published private(set) var status = "Glasses control is off. Voice and ordinary audio work separately."
    @Published private(set) var stageText = "Not started"
    @Published private(set) var activationStatus = "No activation observed."
    @Published private(set) var activationCount = 0
    @Published private(set) var lastIssue: String?
    @Published private(set) var nearby: [GlassesControlDevice] = []
    @Published private(set) var selectedDeviceID: Int?
    @Published private(set) var savedIdentityCount = 0
    @Published private(set) var ownershipMayHaveMoved = false
    @Published private(set) var signIn: MetaSignIn?

    var onActivation: (@MainActor (String) async -> Void)?

    private struct Candidate { let id: UUID; let paired: Bool }
    private var candidates: [Int: Candidate] = [:]
    private var aliases: [UUID: Int] = [:]
    private var nextAlias = 1
    private var account: MetaAccount?
    private var finder: GlassesFinder?
    private var connection: ReGlassKit.GlassesConnection?
    private var accountTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var setupTask: Task<Void, Never>?
    private var connectionTask: Task<Void, Never>?
    private var assistantTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private var stoppingTask: Task<Void, Never>?
    private var activeStops = 0
    private var wakeTasks: [UUID: Task<Void, Never>] = [:]
    private var callbackTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var linkGeneration: UInt64 = 0
    private var scanGeneration: UInt64 = 0
    private var lastActivationUptime = -Double.infinity
    private var signInInProgress = false

    var canTransfer: Bool {
        enabled && !isBusy && configurationReady && account?.status == .signedIn
            && selectedDeviceID.flatMap { candidates[$0] } != nil && !ownershipMayHaveMoved
    }

    init() {
        // Do not attach an app/file/network log sink. The unchanged library retains its local system debug log.
        ReGlassKitLog.setSink(nil)
        do {
            let manager = FileManager.default
            let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true)
            var directory = support.appendingPathComponent("NoraGlassNativeControl", isDirectory: true)
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let made = MetaAccount(storageDirectory: directory)
            account = made
            receiveAccount(made.status)
            accountTask = Task { [weak self, made] in
                for await state in made.statusUpdates() {
                    guard !Task.isCancelled, let self else { return }
                    self.receiveAccount(state)
                }
            }
            refresh()
        } catch { lastIssue = "Control storage is unavailable. No connection or sign-in started." }
    }

    deinit {
        accountTask?.cancel(); scanTask?.cancel(); setupTask?.cancel()
        connectionTask?.cancel(); assistantTask?.cancel(); inputTask?.cancel()
        callbackTask?.cancel()
        for task in wakeTasks.values { task.cancel() }
    }

    func refresh() {
        configurationReady = MetaClient.isConfigured && MetaClient.signInDataError == nil
        configurationImported = MetaClient.hasImportedConfiguration
        if let account { receiveAccount(account.status) }
        do { savedIdentityCount = try GlassesVault.savedGlasses().count }
        catch { savedIdentityCount = 0 }
    }

    func enable() {
        guard !enabled else { return }
        enabled = true
        refresh()
        status = "Enabled. Find glasses or explicitly connect this app's saved setup."
    }

    func disable() {
        enabled = false
        generation &+= 1
        stopDiscovery()
        cancelSignIn()
        let pendingSetup = setupTask
        pendingSetup?.cancel()
        setupTask = nil
        let old = detachConnection()
        let previous = stoppingTask
        activeStops += 1
        stoppingTask = Task {
            await previous?.value
            await pendingSetup?.value
            await old?.stop()
            activeStops -= 1
            updateBusy()
        }
        updateBusy()
        status = "Control is off. Saved identity is retained; disabling does not undo an ownership transfer."
    }

    func startDiscovery() {
        guard enabled, !isBusy else { return }
        stopDiscovery()
        scanGeneration &+= 1
        let mine = scanGeneration
        GlassesBluetooth.start()
        let made = finder ?? GlassesFinder()
        finder = made
        isScanning = true
        lastIssue = nil
        scanTask = Task { [weak self, made] in
            do {
                for try await found in made.scan() {
                    guard !Task.isCancelled, let self, self.enabled, self.scanGeneration == mine else { return }
                    var next: [Int: Candidate] = [:]
                    for device in found {
                        let alias: Int
                        if let existing = self.aliases[device.id] { alias = existing }
                        else {
                            alias = self.nextAlias
                            self.nextAlias += 1
                            self.aliases[device.id] = alias
                        }
                        next[alias] = Candidate(id: device.id, paired: device.connectedToPhone)
                    }
                    self.candidates = next
                    self.nearby = next.keys.sorted().compactMap { id in
                        guard let candidate = next[id] else { return nil }
                        return GlassesControlDevice(id: id, label: "Glasses \(id)", paired: candidate.paired)
                    }
                    if let selected = self.selectedDeviceID, next[selected] == nil { self.selectedDeviceID = nil }
                }
            } catch {
                guard let self, self.scanGeneration == mine else { return }
                self.lastIssue = Self.issue(error)
            }
            guard let self, self.scanGeneration == mine else { return }
            self.isScanning = false
        }
    }

    func stopDiscovery() {
        scanGeneration &+= 1
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func selectDevice(_ id: Int) {
        guard enabled, !isBusy, candidates[id] != nil else { return }
        selectedDeviceID = id
    }

    func importConfiguration(from url: URL) {
        guard enabled, !isBusy, !isConnected else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, size <= 4 * 1024 * 1024 else { throw LocalFailure.invalidImport }
            try MetaClient.importConfiguration(Data(contentsOf: url, options: [.mappedIfSafe]))
            refresh()
            lastIssue = nil
            status = "Configuration imported on this device. Sign-in and ownership transfer are separate actions."
        } catch { lastIssue = "Configuration was not imported. Choose a valid owner-provided configuration file." }
    }

    func beginSignIn() {
        guard enabled, !isBusy, !isConnected, let account else { return }
        refresh()
        guard configurationReady else {
            lastIssue = "Import your owner-provided private configuration before Meta sign-in."
            return
        }
        do {
            signIn = try account.beginSignIn()
            signInInProgress = true
            updateBusy()
            lastIssue = nil
            status = "Complete the sign-in screens supplied by Meta. No transfer starts automatically."
        } catch { lastIssue = Self.issue(error) }
    }

    func cancelSignIn() {
        account?.cancelSignIn()
        signIn?.onScreen = nil
        signIn?.onFinish = nil
        signIn = nil
        signInInProgress = false
        updateBusy()
    }

    /// The view calls this only after the owner confirms the separate ownership warning.
    func transferOwnership() async {
        guard canTransfer, let selected = selectedDeviceID, let candidate = candidates[selected], let account else { return }
        await runSetup(id: candidate.id, paired: candidate.paired, account: account, transfer: true)
    }

    func connectSaved() async {
        guard enabled, !isBusy, let account else { return }
        do {
            let saved = try GlassesVault.savedGlasses()
            guard saved.count == 1, let target = saved.first else {
                lastIssue = saved.isEmpty ? "This app has no saved glasses identity. Complete explicit setup first."
                    : "More than one saved identity exists. No glasses were chosen automatically."
                return
            }
            await runSetup(id: target.id, paired: true, account: account, transfer: false)
        } catch { lastIssue = Self.issue(error) }
    }

    func disconnect() async {
        let old = detachConnection()
        let mine = linkGeneration
        let previous = stoppingTask
        activeStops += 1
        updateBusy()
        let stopped = Task {
            await previous?.value
            await old?.stop()
            activeStops -= 1
            updateBusy()
        }
        stoppingTask = stopped
        await stopped.value
        if linkGeneration == mine { status = "Disconnected. This app's saved identity is retained." }
    }

    private enum LocalFailure: Error { case invalidImport, verificationMissing }

    private func runSetup(id: UUID, paired: Bool, account: MetaAccount, transfer: Bool) async {
        guard enabled, setupTask == nil else { return }
        GlassesBluetooth.start()
        generation &+= 1
        let mine = generation
        stopDiscovery()
        lastIssue = nil
        stageText = transfer ? "Preparing explicit transfer" : "Verifying saved setup"
        let old = detachConnection()
        let stopping = stoppingTask
        let ownership = GlassesOwnership(glasses: id, account: account)
        let made = finder ?? GlassesFinder()
        finder = made
        let task = Task { [weak self] in
            await stopping?.value
            await old?.stop()
            guard let self, self.enabled, self.generation == mine, !Task.isCancelled else { return }
            guard !transfer || !self.ownershipMayHaveMoved else {
                self.lastIssue = "A previous ownership attempt may have moved control. Verify this app's saved setup first."
                return
            }
            defer {
                if ownership.ownerChangeAttempted { self.ownershipMayHaveMoved = true }
            }
            do {
                if !paired { try await made.pair(id) }
                try Task.checkCancellation()
                let progress: @Sendable (SetupStage) -> Void = { [weak self] stage in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == mine else { return }
                        self.stageText = Self.stage(stage)
                    }
                }
                let result = transfer ? try await ownership.transfer(progress: progress)
                    : try await ownership.reconnect(progress: progress)
                guard self.enabled, self.generation == mine, !Task.isCancelled else { return }
                guard let saved = try GlassesVault.savedGlasses().first(where: { $0.serial == result.serial && $0.isVerified }) else {
                    throw LocalFailure.verificationMissing
                }
                try self.startVerifiedConnection(saved)
                self.stageText = "Setup verified"
                self.refresh()
            } catch {
                guard self.generation == mine else { return }
                self.lastIssue = Self.issue(error)
                self.status = ownership.ownerChangeAttempted
                    ? "Setup did not finish. Ownership may have moved; use saved-setup verification before another transfer."
                    : "Setup did not finish. No automatic retry or alternative authorization was attempted."
            }
        }
        setupTask = task
        updateBusy()
        await task.value
        if generation == mine { setupTask = nil; updateBusy() }
    }

    private func startVerifiedConnection(_ saved: SavedGlasses) throws {
        let made = try ReGlassKit.GlassesConnection(glasses: saved)
        connection = made
        linkGeneration &+= 1
        let mine = linkGeneration
        let assistant = made.assistant
        connectionTask = Task { [weak self, made] in
            for await update in made.updates() {
                guard !Task.isCancelled, let self, self.enabled, self.linkGeneration == mine else { return }
                switch update.connection {
                case .connecting: self.isConnected = false; self.status = "Connecting to this app's verified glasses."
                case .connected: self.isConnected = true; self.status = "Control link connected. Physical-button activation still needs a device test."
                case .waiting: self.isConnected = false; self.assistantAvailable = false; self.status = "Control link waiting to reconnect."
                case .refused: self.isConnected = false; self.assistantAvailable = false; self.status = "The glasses refused this app's saved identity."
                }
            }
        }
        assistantTask = Task { [weak self] in
            for await event in assistant.events {
                guard !Task.isCancelled, let self, self.enabled, self.linkGeneration == mine else { return }
                switch event {
                case .availability(let available): self.assistantAvailable = available
                case .wake(let turn):
                    let source = "Assistant activation (physical source unknown)"
                    self.observeActivation(source)
                    let ticket = UUID()
                    self.wakeTasks[ticket] = Task { [weak self] in
                        await assistant.endTurn(turn)
                        guard let self else { return }
                        self.wakeTasks[ticket] = nil
                        guard !Task.isCancelled, self.enabled, self.linkGeneration == mine else { return }
                        self.queueActivation(source, generation: mine)
                    }
                default:
                    // Assistant microphone buffers are deliberately discarded: no recording/transcription/upload.
                    break
                }
            }
        }
        inputTask = Task { [weak self, made] in
            for await event in made.inputs() {
                guard !Task.isCancelled, let self, self.enabled, self.linkGeneration == mine else { return }
                let source: String
                switch event.kind {
                case .actionButton: source = "Physical action-button release"
                case .actionButtonLong: source = "Physical action-button long release"
                default: continue
                }
                self.observeActivation(source)
                self.queueActivation(source, generation: mine)
            }
        }
        made.start()
    }

    private func observeActivation(_ source: String) {
        activationCount += 1
        activationStatus = "Observed: \(source)."
    }

    private func queueActivation(_ source: String, generation mine: UInt64) {
        guard callbackTask == nil else { return }
        callbackTask = Task { [weak self] in
            // Coalesce the raw button and assistant wake that one gesture may generate.
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            guard let self else { return }
            defer { if self.linkGeneration == mine { self.callbackTask = nil } }
            for _ in 0..<80 {
                guard !Task.isCancelled, self.enabled, self.linkGeneration == mine else { return }
                if self.wakeTasks.isEmpty { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard self.wakeTasks.isEmpty else {
                self.activationStatus = "Activation observed, but ending the assistant turn did not finish. No handoff requested."
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            guard self.enabled, self.linkGeneration == mine, !Task.isCancelled,
                  now - self.lastActivationUptime >= 2 else { return }
            guard let callback = self.onActivation else {
                self.activationStatus = "Activation observed. No Voice handoff is attached."
                return
            }
            self.lastActivationUptime = now
            self.activationStatus = "Activation delivered to the app's Voice handler; Voice startup is not confirmed here."
            await callback(source)
        }
    }

    private func detachConnection() -> ReGlassKit.GlassesConnection? {
        linkGeneration &+= 1
        connectionTask?.cancel(); assistantTask?.cancel(); inputTask?.cancel(); callbackTask?.cancel()
        connectionTask = nil; assistantTask = nil; inputTask = nil; callbackTask = nil
        for task in wakeTasks.values { task.cancel() }
        wakeTasks.removeAll()
        let old = connection
        connection = nil
        isConnected = false
        assistantAvailable = false
        return old
    }

    private func receiveAccount(_ state: MetaAccount.Status) {
        switch state {
        case .signedOut: accountText = "Signed out"; signInInProgress = false
        case .signingIn: accountText = "Signing in"; signInInProgress = true
        case .signedIn: accountText = "Signed in"; signInInProgress = false; signIn = nil
        case .failed: accountText = "Sign-in failed"; signInInProgress = false; signIn = nil
        }
        updateBusy()
    }

    private func updateBusy() { isBusy = setupTask != nil || signInInProgress || activeStops > 0 }

    private static func stage(_ value: SetupStage) -> String {
        switch value {
        case .account: "Checking owner account"
        case .connect: "Connecting"
        case .ownership: "Awaiting normal ownership authorization"
        case .secure: "Verifying the saved identity"
        case .finish: "Checking the connected glasses"
        }
    }

    private static func issue(_ error: any Error) -> String {
        guard let error = error as? ReGlassError else { return "Control operation failed. No automatic retry was attempted." }
        return switch error {
        case .bluetoothOff: "Bluetooth is off."
        case .bluetoothDenied: "Bluetooth access is denied for this app."
        case .bluetoothUnsupported: "Bluetooth is unavailable."
        case .missingClientCredentials, .missingSignInData: "Owner-provided private configuration is required."
        case .signInRequired: "Normal owner Meta sign-in is required."
        case .metaRejected(let status): "Meta declined setup (HTTP \(status)). No automatic retry was attempted."
        case .noAnswer, .timedOut: "The glasses did not answer before the connection timeout."
        case .linkLost: "The control connection dropped. The saved setup was retained."
        case .keyUnavailable: "Unlock the iPhone to access this app's saved setup."
        case .noSavedIdentity: "This app has no saved owner identity."
        case .verificationIncomplete: "This app's setup has not been verified."
        case .keyRefused: "The glasses refused this app's saved identity."
        case .cancelled: "Control operation cancelled. A pending ownership attempt may still require saved-setup verification."
        default: "Control operation failed. No automatic retry or authorization workaround was attempted."
        }
    }
}
