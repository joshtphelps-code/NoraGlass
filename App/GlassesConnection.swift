import Combine
import CoreBluetooth
import Foundation
import MWDATCore
import NoraNativeCore

struct GlassesSummary: Identifiable {
    let id: Int
    let kind: String
    let link: String
    let compatibility: String
}

@MainActor
final class GlassesConnection: ObservableObject {
    @Published private(set) var configured = false
    @Published private(set) var registrationText = "Not configured"
    @Published private(set) var sessionText = "Not started"
    @Published private(set) var devices: [GlassesSummary] = []
    @Published private(set) var lastIssue: String?
    @Published private(set) var isWorking = false
    @Published private(set) var sdkDeviceCount = 0
    @Published private(set) var unresolvedDeviceCount = 0
    @Published private(set) var deviceStreamUpdateCount = 0
    @Published private(set) var bluetoothAuthorizationText = "Not checked"
    @Published private(set) var discoveryUpdateSource = "Not refreshed"

    private struct ObservedDevice: Sendable {
        let device: Device
        let summaryID: Int
        let generation: UInt64
        var link: LinkState
        var compatibility: Compatibility
        let tokens: [any AnyListenerToken]
    }

    private var configurationAttempted = false
    private var wearables: (any WearablesInterface)?
    private var registrationState: RegistrationState = .unavailable
    private var registrationRequestInFlight = false
    private var callbacksInFlight = 0
    private var registrationTask: Task<Void, Never>?
    private var devicesTask: Task<Void, Never>?
    private var observedDevices: [DeviceIdentifier: ObservedDevice] = [:]
    private var sdkDeviceIdentifiers: [DeviceIdentifier] = []
    private var summaryIDs: [DeviceIdentifier: Int] = [:]
    private var nextSummaryID = 1
    private var nextDeviceGeneration: UInt64 = 0
    private var session: DeviceSession?
    private var hasCreatedSession = false
    private var sessionState: DeviceSessionState?
    private var sessionGeneration: UInt64 = 0
    private var sessionStateTask: Task<Void, Never>?
    private var sessionErrorTask: Task<Void, Never>?

    var isRegistered: Bool { registrationState == .registered }

    var emptyDeviceMessage: String {
        guard configured else { return "Connection setup is not available yet. Check any issue shown above." }
        guard isRegistered else { return "Register this app through Meta AI first." }
        if sdkDeviceCount == 0 {
            return "Registered. No glasses are reported to this app yet. Check Bluetooth access, keep the glasses connected in Meta AI, then refresh."
        }
        return "Registered. Glasses were reported, but device details are not available yet. Refresh status."
    }

    var canStartSession: Bool {
        configured && isRegistered && !isWorking
            && session == nil && sdkDeviceIdentifiers.count == 1
    }

    deinit {
        registrationTask?.cancel()
        devicesTask?.cancel()
        sessionStateTask?.cancel()
        sessionErrorTask?.cancel()
        session?.stop()
        let tokens = observedDevices.values.flatMap(\.tokens)
        Task {
            for token in tokens { await token.cancel() }
        }
    }

    /// Configuration and read-only observation do not register or start a session.
    func configure() {
        guard !configurationAttempted else { return }
        configurationAttempted = true
        do {
            try Wearables.configure()
        } catch {
            lastIssue = Self.code(error)
            registrationText = "Configuration failed"
            return
        }

        let wearables = Wearables.shared
        self.wearables = wearables
        configured = true
        refreshStatus(source: "Configuration snapshot")

        registrationTask = Task { [weak self, wearables] in
            for await state in wearables.registrationStateStream() {
                guard !Task.isCancelled, let self else { return }
                self.receiveRegistration(state)
            }
        }
        devicesTask = Task { [weak self, wearables] in
            for await identifiers in wearables.devicesStream() {
                guard !Task.isCancelled, let self else { return }
                self.deviceStreamUpdateCount += 1
                self.receiveDevices(identifiers, source: "Device stream")
            }
        }
    }

    /// A bounded read-only snapshot; this never registers or starts a session.
    func refreshStatus() {
        refreshStatus(source: "Status refresh")
    }

    private func refreshStatus(source: String) {
        bluetoothAuthorizationText = Self.bluetoothAuthorizationLabel()
        guard configured, let wearables else {
            discoveryUpdateSource = "Not configured"
            return
        }
        receiveRegistration(wearables.registrationState)
        receiveDevices(wearables.devices, source: source)
    }

    /// Only an explicit UI action invokes Meta AI's owner-approved registration.
    func register() async {
        guard configured, let wearables else {
            lastIssue = "ConnectionCheck.notConfigured"
            return
        }
        guard !registrationRequestInFlight, callbacksInFlight == 0,
              registrationState != .registering else { return }
        guard wearables.registrationState != .registered else {
            refreshStatus(source: "Registration status snapshot")
            return
        }

        lastIssue = nil
        registrationRequestInFlight = true
        updateWorkingState()
        defer {
            registrationRequestInFlight = false
            updateWorkingState()
        }
        do {
            try await wearables.startRegistration()
        } catch {
            lastIssue = Self.code(error)
        }
        refreshStatus(source: "Registration result snapshot")
    }

    func handleCallback(_ url: URL) async {
        guard AppLinks.isMetaCallback(url) else { return }
        configure()
        guard configured, let wearables else { return }

        lastIssue = nil
        callbacksInFlight += 1
        updateWorkingState()
        defer {
            callbacksInFlight -= 1
            updateWorkingState()
        }
        do {
            let handled = try await wearables.handleUrl(url)
            if !handled {
                lastIssue = "ConnectionCheck.callbackNotHandled"
            }
        } catch {
            lastIssue = Self.code(error)
        }
        refreshStatus(source: "Callback snapshot")
    }

    /// Only an explicit action can attempt a session for one SDK-reported ID.
    func startSession() {
        guard configured, let wearables else {
            lastIssue = "ConnectionCheck.notConfigured"
            return
        }
        refreshStatus(source: "Session check snapshot")
        guard registrationState == .registered else {
            lastIssue = "DeviceSessionError.notRegistered"
            return
        }
        guard session == nil, !isWorking else { return }
        guard sdkDeviceIdentifiers.count == 1, let identifier = sdkDeviceIdentifiers.first else {
            lastIssue = sdkDeviceIdentifiers.isEmpty
                ? "ConnectionCheck.noReportedDevice"
                : "ConnectionCheck.multipleReportedDevices"
            return
        }

        lastIssue = nil
        sessionStateTask?.cancel()
        sessionErrorTask?.cancel()
        sessionGeneration &+= 1
        let generation = sessionGeneration
        do {
            let newSession = try wearables.createSession(
                deviceSelector: SpecificDeviceSelector(device: identifier)
            )
            session = newSession
            hasCreatedSession = true
            let states = newSession.stateStream()
            let errors = newSession.errorStream()
            sessionStateTask = Task { [weak self] in
                for await state in states {
                    guard !Task.isCancelled, let self,
                          self.sessionGeneration == generation else { return }
                    self.receiveSession(state)
                }
            }
            sessionErrorTask = Task { [weak self] in
                for await error in errors {
                    guard !Task.isCancelled, let self,
                          self.sessionGeneration == generation else { return }
                    self.lastIssue = Self.code(error)
                }
            }
            try newSession.start()
            // A successful start() call alone is not evidence of .started.
            receiveSession(newSession.state)
        } catch {
            stopSession()
            lastIssue = Self.code(error)
        }
    }

    func stopSession() {
        // Invalidate queued callbacks before asking the SDK to stop.
        sessionGeneration &+= 1
        sessionStateTask?.cancel()
        sessionErrorTask?.cancel()
        sessionStateTask = nil
        sessionErrorTask = nil
        let oldSession = session
        session = nil
        sessionState = hasCreatedSession ? .stopped : nil
        sessionText = hasCreatedSession ? "Stopped" : "Not started"
        oldSession?.stop()
        updateWorkingState()
    }

    private func receiveRegistration(_ state: RegistrationState) {
        registrationState = state
        switch state {
        case .unavailable: registrationText = "Unavailable"
        case .available: registrationText = "Ready to register"
        case .registering: registrationText = "Awaiting Meta AI"
        case .registered: registrationText = "Registered"
        }
        if state != .registered, session != nil { stopSession() }
        updateWorkingState()
    }

    private func receiveDevices(_ identifiers: [DeviceIdentifier], source: String) {
        guard let wearables else { return }
        let uniqueIdentifiers = Set(identifiers)
        sdkDeviceIdentifiers = Array(uniqueIdentifiers)
        sdkDeviceCount = uniqueIdentifiers.count
        discoveryUpdateSource = source
        bluetoothAuthorizationText = Self.bluetoothAuthorizationLabel()
        var unresolvedIdentifiers: Set<DeviceIdentifier> = []
        for identifier in Array(observedDevices.keys) where !uniqueIdentifiers.contains(identifier) {
            if let removed = observedDevices.removeValue(forKey: identifier) {
                cancel(removed.tokens)
            }
        }
        for identifier in uniqueIdentifiers {
            guard let device = wearables.deviceForIdentifier(identifier) else {
                unresolvedIdentifiers.insert(identifier)
                if let removed = observedDevices.removeValue(forKey: identifier) {
                    cancel(removed.tokens)
                }
                continue
            }
            if var current = observedDevices[identifier], current.device === device {
                current.link = device.linkState
                current.compatibility = device.compatibility()
                observedDevices[identifier] = current
                continue
            }
            if let removed = observedDevices.removeValue(forKey: identifier) {
                cancel(removed.tokens)
            }
            let summaryID: Int
            if let existing = summaryIDs[identifier] {
                summaryID = existing
            } else {
                summaryID = nextSummaryID
                nextSummaryID += 1
                summaryIDs[identifier] = summaryID
            }
            nextDeviceGeneration &+= 1
            let generation = nextDeviceGeneration
            let linkToken = device.addLinkStateListener { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self, var current = self.observedDevices[identifier],
                          current.generation == generation else { return }
                    current.link = state
                    self.observedDevices[identifier] = current
                    self.publishDevices()
                }
            }
            let compatibilityToken = device.addCompatibilityListener { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, var current = self.observedDevices[identifier],
                          current.generation == generation else { return }
                    current.compatibility = value
                    self.observedDevices[identifier] = current
                    self.publishDevices()
                }
            }
            observedDevices[identifier] = ObservedDevice(
                device: device, summaryID: summaryID, generation: generation,
                link: device.linkState, compatibility: device.compatibility(),
                tokens: [linkToken, compatibilityToken]
            )
        }
        unresolvedDeviceCount = unresolvedIdentifiers.count
        publishDevices()
    }

    private func publishDevices() {
        // Only an app-local integer and public enum labels leave this adapter.
        devices = observedDevices.values.sorted { $0.summaryID < $1.summaryID }.map {
            GlassesSummary(id: $0.summaryID, kind: Self.kind($0.device.deviceType()),
                           link: Self.link($0.link), compatibility: Self.compatibility($0.compatibility))
        }
    }

    private func receiveSession(_ state: DeviceSessionState) {
        sessionState = state
        switch state {
        case .idle: sessionText = "Idle"
        case .starting: sessionText = "Starting"
        case .started: sessionText = "Started"
        case .paused: sessionText = "Paused"
        case .stopping: sessionText = "Stopping"
        case .stopped:
            sessionText = "Stopped"
            session = nil
        }
        // Keep the current generation's error stream until it ends naturally;
        // a terminal state and its public error can arrive in either order.
        updateWorkingState()
    }

    private func updateWorkingState() {
        isWorking = registrationRequestInFlight || callbacksInFlight > 0
            || registrationState == .registering
            || sessionState == .starting || sessionState == .stopping
    }

    private func cancel(_ tokens: [any AnyListenerToken]) {
        Task {
            for token in tokens { await token.cancel() }
        }
    }

    private static func bluetoothAuthorizationLabel() -> String {
        switch CBManager.authorization {
        case .notDetermined: "Not determined"
        case .restricted: "Restricted"
        case .denied: "Denied"
        case .allowedAlways: "Allowed"
        @unknown default: "Unknown"
        }
    }

    private static func kind(_ value: DeviceType) -> String {
        switch value {
        case .unknown: "Unknown glasses"
        case .rayBanMeta: "Ray-Ban Meta"
        case .oakleyMetaHSTN: "Oakley Meta HSTN"
        case .oakleyMetaVanguard: "Oakley Meta Vanguard"
        case .metaRayBanDisplay: "Meta Ray-Ban Display"
        case .rayBanMetaOptics: "Ray-Ban Meta Optics"
        case .metaGlasses: "Meta glasses"
        @unknown default: "Unrecognized glasses type"
        }
    }

    private static func link(_ value: LinkState) -> String {
        switch value {
        case .disconnected: "Disconnected"
        case .connecting: "Connecting"
        case .connected: "Connected"
        }
    }

    private static func compatibility(_ value: Compatibility) -> String {
        switch value {
        case .undefined: "Unknown"
        case .compatible: "Compatible"
        case .deviceUpdateRequired: "Glasses update required"
        case .sdkUpdateRequired: "App SDK update required"
        @unknown default: "Unrecognized compatibility"
        }
    }

    // Never forward SDK descriptions, associated strings, URLs, or credentials.
    private static func code(_ error: WearablesError) -> String {
        switch error {
        case .internalError: "WearablesError.internalError"
        case .alreadyConfigured: "WearablesError.alreadyConfigured"
        case .configurationError: "WearablesError.configurationError"
        case .missingInfoDictionary: "WearablesError.missingInfoDictionary"
        case .missingBundleIdentifier: "WearablesError.missingBundleIdentifier"
        case .missingAppName: "WearablesError.missingAppName"
        case .missingAppVersion: "WearablesError.missingAppVersion"
        case .missingBuildNumber: "WearablesError.missingBuildNumber"
        @unknown default: "WearablesError.unrecognized"
        }
    }

    private static func code(_ error: RegistrationError) -> String {
        switch error {
        case .alreadyRegistered: "RegistrationError.alreadyRegistered"
        case .configurationInvalid: "RegistrationError.configurationInvalid"
        case .metaAINotInstalled: "RegistrationError.metaAINotInstalled"
        case .networkUnavailable: "RegistrationError.networkUnavailable"
        case .unknown: "RegistrationError.unknown"
        case .unauthorized: "Meta AI has not authorized this app. Check Developer Mode and your verified developer/test account. (RegistrationError.unauthorized)"
        @unknown default: "RegistrationError.unrecognized"
        }
    }

    private static func code(_ error: WearablesHandleURLError) -> String {
        switch error {
        case .registrationError: "WearablesHandleURLError.registrationError"
        case .unregistrationError: "WearablesHandleURLError.unregistrationError"
        @unknown default: "WearablesHandleURLError.unrecognized"
        }
    }

    private static func code(_ error: DeviceSessionError) -> String {
        switch error {
        case .noEligibleDevice: "DeviceSessionError.noEligibleDevice"
        case .sessionAlreadyStopped: "DeviceSessionError.sessionAlreadyStopped"
        case .sessionAlreadyExists: "DeviceSessionError.sessionAlreadyExists"
        case .sessionIdle: "DeviceSessionError.sessionIdle"
        case .capabilityAlreadyActive: "DeviceSessionError.capabilityAlreadyActive"
        case .capabilityNotFound: "DeviceSessionError.capabilityNotFound"
        case .unexpectedError: "DeviceSessionError.unexpectedError"
        case .thermalCritical: "DeviceSessionError.thermalCritical"
        case .thermalEmergency: "DeviceSessionError.thermalEmergency"
        case .peakPowerShutdown: "DeviceSessionError.peakPowerShutdown"
        case .batteryCritical: "DeviceSessionError.batteryCritical"
        case .datAppOnTheGlassesUpdateRequired: "DeviceSessionError.datAppOnTheGlassesUpdateRequired"
        case .dwaUnavailable: "DeviceSessionError.dwaUnavailable"
        case .insufficientSDKVersion: "DeviceSessionError.insufficientSDKVersion"
        case .dwaOutOfStuRange: "DeviceSessionError.dwaOutOfStuRange"
        case .notRegistered: "DeviceSessionError.notRegistered"
        case .deviceNotWorn: "DeviceSessionError.deviceNotWorn"
        @unknown default: "DeviceSessionError.unrecognized"
        }
    }
}
