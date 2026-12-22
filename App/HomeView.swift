import SwiftUI
import UIKit
import NoraNativeCore

struct HomeView: View {
    @ObservedObject var connection: GlassesConnection
    @AppStorage("shortcutName") private var shortcutName = "Nora"
    @State private var shortcutStatus: String?
    @State private var handingOff = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Shortcut name", text: $shortcutName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(action: openVoice) {
                        Label("Start Nora Voice", systemImage: "waveform")
                    }
                    .disabled(handingOff || AppLinks.shortcut(named: shortcutName) == nil)
                    if let shortcutStatus { Text(shortcutStatus).font(.footnote) }
                } header: {
                    Text("ChatGPT Voice")
                } footer: {
                    Text("Uses your existing iOS Shortcut. An accepted handoff does not confirm that ChatGPT started or which microphone it uses.")
                }

                Section {
                    LabeledContent("App registration", value: connection.registrationText)
                    LabeledContent("Device session", value: connection.sessionText)
                    if connection.isRegistered {
                        Button("Refresh glasses list") { connection.refreshStatus() }
                            .disabled(!connection.configured || connection.isWorking)
                    } else {
                        Button("Connect through Meta AI") {
                            Task { await connection.register() }
                        }
                        .disabled(!connection.configured || connection.isWorking)
                    }
                    Button("Check glasses connection") { connection.startSession() }
                        .disabled(!connection.canStartSession || connection.isWorking)
                    Button("Stop connection check") { connection.stopSession() }
                    if let issue = connection.lastIssue {
                        Text(issue).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Official Meta connection")
                } footer: {
                    Text("Keep the glasses paired with Meta AI. In Meta AI's Settings → App Info, tap App version five times to reveal Developer Mode. Meta requires a verified developer account and designated test account. Registration opens Meta AI for approval; it does not use ReGlass ownership transfer.")
                }

                Section {
                    LabeledContent("Reported by SDK", value: String(connection.sdkDeviceCount))
                    LabeledContent("Resolved in app", value: String(connection.devices.count))
                    LabeledContent("Bluetooth access", value: connection.bluetoothAuthorizationText)
                    DisclosureGroup("Discovery details") {
                        LabeledContent("Unresolved devices", value: String(connection.unresolvedDeviceCount))
                        LabeledContent("SDK list updates", value: String(connection.deviceStreamUpdateCount))
                        LabeledContent("Update source", value: connection.discoveryUpdateSource)
                            .font(.footnote)
                        Text("Refresh reads the current status. SDK list updates count notifications received from Meta's SDK.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if connection.devices.isEmpty {
                        Text(connection.emptyDeviceMessage)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(connection.devices) { device in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(device.kind).font(.headline)
                            Text("Link: \(device.link)")
                            Text("Compatibility: \(device.compatibility)")
                        }
                    }
                } header: {
                    Text("Glasses discovery")
                } footer: {
                    Text("Reported is Meta's SDK list; resolved is the device information available to this app. Discovery, compatibility and a started session are separate checks. None confirms action-button, recording or background support.")
                }

                Section("This connection probe") {
                    Text("Original app · official DAT SDK 1.2.0")
                    LabeledContent("App version", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
                    Text("No microphone capture or camera access. Connection checks stop when the app enters the background.")
                    Text("The Audio model and its physical action button still need a device test.")
                    LabeledContent("Installed identity", value: Bundle.main.bundleIdentifier ?? "Unavailable")
                        .font(.caption)
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("NoraGlass Native")
        }
    }

    private func openVoice() {
        guard !handingOff, let url = AppLinks.shortcut(named: shortcutName) else { return }
        handingOff = true
        connection.stopSession()
        UIApplication.shared.open(url, options: [:]) { accepted in
            Task { @MainActor in
                shortcutStatus = accepted
                    ? "iOS accepted the Shortcut request. Confirm Voice and glasses audio in ChatGPT."
                    : "iOS could not open Shortcuts. Check that your Shortcut exists."
                handingOff = false
            }
        }
    }
}
