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
                    Button("Connect through Meta AI") {
                        Task { await connection.register() }
                    }
                    .disabled(!connection.configured || connection.isWorking)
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
                    if connection.devices.isEmpty {
                        Text("No device reported yet. Complete registration in Meta AI first.")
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
                    Text("Devices reported by Meta")
                } footer: {
                    Text("Discovery, compatibility and a started session are separate checks. None confirms action-button, recording or background support.")
                }

                Section("This first build") {
                    Text("Original app · official DAT SDK 1.2.0")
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
