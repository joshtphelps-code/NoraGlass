import ReGlassKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
struct GlassesControlView: View {
    @ObservedObject var control: GlassesControl
    @State private var importing = false
    @State private var confirmingTransfer = false
    @State private var importMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle("Enable glasses control", isOn: Binding(
                    get: { control.enabled },
                    set: { if $0 { control.enable() } else { control.disable() } }
                ))
                Text(control.status).font(.footnote)
            } footer: {
                Text("Opting in enables a glasses control service that can receive assistant microphone audio. This app discards that audio without recording, transcription or upload. Voice and ordinary Bluetooth audio remain available with control off.")
            }

            if control.enabled {
                Section("Private setup configuration") {
                    LabeledContent("Configuration", value: control.configurationReady ? "Ready" : "Needed")
                    Button("Import Owner Configuration") { importing = true }
                        .disabled(control.isBusy || control.isConnected)
                    if let importMessage { Text(importMessage).font(.footnote) }
                    Text("Choose your existing owner-provided private configuration in Files. It is imported on this device; it is not included in this app or uploaded by this screen. Import does not sign in or transfer ownership. Delete any unneeded external copy yourself.")
                        .font(.footnote)
                }

                Section("Owner Meta account") {
                    LabeledContent("Sign-in", value: control.accountText)
                    Button("Sign In with Meta") { control.beginSignIn() }
                        .disabled(!control.configurationReady || control.isBusy || control.isConnected)
                    Text("Meta supplies the sign-in screens. Enter your own account information there. Completing sign-in does not start ownership transfer.")
                        .font(.footnote)
                }

                Section("Find and select glasses") {
                    if control.isScanning {
                        Button("Stop Discovery") { control.stopDiscovery() }
                    } else {
                        Button("Find Glasses") { control.startDiscovery() }
                            .disabled(control.isBusy)
                    }
                    if control.nearby.isEmpty {
                        Text("No glasses listed. Discovery starts only when you tap Find Glasses.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(control.nearby) { device in
                        Button {
                            control.selectDevice(device.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(device.label)
                                    Text(device.paired ? "Already connected to this iPhone" : "May require the iOS pairing prompt")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if control.selectedDeviceID == device.id { Image(systemName: "checkmark.circle.fill") }
                            }
                        }
                        .disabled(control.isBusy)
                    }
                    Button("Transfer Ownership to This App") { confirmingTransfer = true }
                        .disabled(!control.canTransfer)
                    if control.ownershipMayHaveMoved {
                        Text("An ownership attempt may already have moved control. Verify the saved setup before attempting another transfer. This app never discards or replaces its saved identity automatically.")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }

                Section("This app's saved setup") {
                    LabeledContent("Saved glasses", value: String(control.savedIdentityCount))
                    LabeledContent("Setup step", value: control.stageText)
                    Button("Connect / Verify Saved Setup") {
                        Task { await control.connectSaved() }
                    }
                    .disabled(control.isBusy || control.savedIdentityCount != 1)
                    Button("Disconnect Control") {
                        Task { await control.disconnect() }
                    }
                    .disabled(control.isBusy)
                    Button("Refresh Setup Status") { control.refresh() }
                        .disabled(control.isBusy)
                }

                Section("Activation evidence") {
                    LabeledContent("Control link", value: control.isConnected ? "Connected" : "Not connected")
                    LabeledContent("Assistant service", value: control.assistantAvailable ? "Available" : "Not available")
                    LabeledContent("Observed activations", value: String(control.activationCount))
                    Text(control.activationStatus).font(.footnote)
                    Text("The physical button may emit an action-button event or an assistant activation; this still requires a device test. Assistant activations do not identify their physical source. Receiving an event or accepting a Shortcut URL does not confirm ChatGPT Voice startup, its microphone route, or locked-phone operation.")
                        .font(.footnote)
                }
            }

            if let issue = control.lastIssue {
                Section("Issue") { Text(issue).foregroundStyle(.orange) }
            }
        }
        .navigationTitle("Glasses Control")
        .privacySensitive()
        .onAppear { control.refresh() }
        .confirmationDialog("Transfer glasses ownership?", isPresented: $confirmingTransfer, titleVisibility: .visible) {
            Button("Authorize Transfer to This App", role: .destructive) {
                Task { await control.transferOwnership() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This asks Meta to authorize this app as the glasses' owner. It can replace the current controlling app, including Meta AI, even if later verification fails. The old app's files are not imported or changed. Reconnecting later uses this app's own saved identity. Proceed only for the glasses you selected and own.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                control.importConfiguration(from: url)
                importMessage = nil
            case .failure:
                importMessage = "No configuration was imported."
            }
        }
        .sheet(isPresented: Binding(get: { control.signIn != nil }, set: { if !$0 { control.cancelSignIn() } })) {
            if let signIn = control.signIn {
                NativeMetaSignInView(signIn: signIn, cancel: control.cancelSignIn)
                    .id(ObjectIdentifier(signIn))
            }
        }
    }
}

@MainActor
private final class NativeMetaSignInFlow: ObservableObject {
    let signIn: MetaSignIn
    @Published private(set) var screen: MetaSignIn.Screen?
    @Published private(set) var finished = false

    init(_ signIn: MetaSignIn) {
        self.signIn = signIn
        signIn.onScreen = { [weak self] in self?.screen = $0 }
        signIn.onFinish = { [weak self] in self?.finished = true }
    }

    func perform(_ action: MetaSignIn.Action) {
        guard !finished, screen?.isBusy != true else { return }
        signIn.perform(action)
    }
}

@MainActor
private struct NativeMetaSignInView: View {
    @StateObject private var flow: NativeMetaSignInFlow
    let cancel: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var captured = UIScreen.main.isCaptured

    init(signIn: MetaSignIn, cancel: @escaping () -> Void) {
        _flow = StateObject(wrappedValue: NativeMetaSignInFlow(signIn))
        self.cancel = cancel
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Your sign-in information goes to Meta through the library's normal sign-in flow. It is not logged by this screen.")
                        .font(.footnote)
                }
                if flow.finished {
                    ProgressView("Finishing sign-in…")
                } else if let screen = flow.screen {
                    ForEach(Array(screen.items.enumerated()), id: \.offset) { _, item in
                        itemView(item, busy: screen.isBusy)
                    }
                    if screen.isBusy || screen.isLoading { ProgressView("Waiting for Meta…") }
                    if let message = screen.message { Text(message).font(.footnote) }
                    if let dialog = screen.dialog {
                        Section(dialog.title ?? "Meta sign-in") {
                            if let message = dialog.message { Text(message) }
                            ForEach(Array(dialog.buttons.enumerated()), id: \.offset) { _, button in
                                Button(button.label) { flow.signIn.choose(button) }
                            }
                            if dialog.buttons.isEmpty {
                                Button("OK") { flow.signIn.dismissDialog() }
                            }
                        }
                    }
                    if screen.canGoBack {
                        Button("Back") {
                            if let back = screen.back { flow.perform(back) }
                            else { flow.signIn.goBack() }
                        }
                        .disabled(screen.isBusy)
                    }
                } else { ProgressView("Opening Meta sign-in…") }
            }
            .navigationTitle("Meta Sign-in")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) } }
            .overlay {
                if scenePhase != .active || captured {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay(Text(captured ? "Stop screen recording to continue sign-in." : "Sign-in hidden"))
                }
            }
        }
        .privacySensitive()
        .onAppear { flow.signIn.start() }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
        }
    }

    @ViewBuilder
    private func itemView(_ item: MetaSignIn.Item, busy: Bool) -> some View {
        switch item {
        case .heading(let text): Text(text).font(.headline)
        case .paragraph(let paragraph):
            if paragraph.spans.isEmpty {
                Text(paragraph.text).foregroundStyle(paragraph.isError ? Color.red : Color.primary)
            } else {
                VStack(alignment: .leading) {
                    ForEach(Array(paragraph.spans.enumerated()), id: \.offset) { _, span in
                        if let action = span.action {
                            Button(span.text) { flow.perform(action) }.disabled(busy)
                        } else { Text(span.text).foregroundStyle(span.isError ? Color.red : Color.primary) }
                    }
                }
            }
        case .field(let field):
            NativeMetaSignInField(field: field, signIn: flow.signIn, busy: busy)
                .id(field.id)
        case .button(let button):
            Button(button.label) { flow.perform(button.action) }
                .disabled(busy || !button.isEnabled)
        }
    }
}

@MainActor
private struct NativeMetaSignInField: View {
    let field: MetaSignIn.Field
    let signIn: MetaSignIn
    let busy: Bool
    @State private var value: String
    @State private var revision: UInt64
    @FocusState private var focused: Bool

    init(field: MetaSignIn.Field, signIn: MetaSignIn, busy: Bool) {
        self.field = field
        self.signIn = signIn
        self.busy = busy
        _value = State(initialValue: field.text)
        _revision = State(initialValue: field.editRevision)
    }

    private var text: Binding<String> {
        Binding(get: { value }, set: { newValue in
            let bounded = String(newValue.prefix(min(field.maxLength ?? 4096, 4096)))
            guard bounded != value else { return }
            value = bounded
            revision &+= 1
            signIn.setText(field, bounded, revision: revision)
        })
    }

    private var keyboard: UIKeyboardType {
        switch field.keyboard {
        case .email: .emailAddress
        case .number: .numberPad
        case .default: .default
        }
    }

    var body: some View {
        TextField(field.label.isEmpty ? field.placeholder : field.label, text: text)
            .keyboardType(keyboard)
            .textContentType(field.isOneTimeCode ? .oneTimeCode : .username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .disabled(busy || !field.isEnabled)
            .onSubmit { if let submit = field.submit { signIn.perform(submit) } }
            .onChange(of: focused) { _, hasFocus in
                if let action = hasFocus ? field.onFocus : field.onBlur { signIn.perform(action) }
            }
            .onChange(of: field.text) { _, incoming in
                if field.editRevision >= revision { value = incoming; revision = field.editRevision }
            }
            .privacySensitive()
    }
}
