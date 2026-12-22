import NoraGlassCore
import SwiftUI

/// Available before glasses setup, so the existing Shortcut can be tested before any ownership decision.
struct NoraGlassView: View {
    @ObservedObject private var router = ShortcutActionRouter.shared

    var body: some View {
        Form {
            Section {
                TextField("Shortcut name", text: $router.shortcutName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    router.testShortcut()
                } label: {
                    Label("Start ChatGPT Voice", systemImage: "waveform.circle.fill")
                }
                .disabled(router.opening)
                Text(router.status).font(.footnote).accessibilityIdentifier("noraglass.voice.status")
            } header: {
                Text("ChatGPT Voice")
            } footer: {
                Text("Create the iOS Shortcut Nora with ChatGPT’s Start voice conversation action. This button opens that Shortcut; no separate AI API key is needed. A successful handoff does not verify Voice startup or audio routing.")
            }

            Section {
                Picker("Mode", selection: $router.mode) {
                    Text("Nora Shortcut").tag(VoiceMode.shortcut)
                    Text("Upstream ReGlass assistant").tag(VoiceMode.upstream)
                }
                if router.mode == .shortcut {
                    Picker("Voice gesture", selection: $router.gesture) {
                        ForEach(VoiceGesture.allCases, id: \.self) { gesture in
                            Text(gesture.label).tag(gesture)
                        }
                    }
                }
                Text("Choose the event that works on your glasses. Button and touchpad events can differ by device.")
                    .font(.footnote)
                Text(router.lastInput).font(.footnote)
            } header: {
                Text("Glasses activation")
            } footer: {
                Text("Only events the glasses actually send can activate Voice. Assistant activation may come from a wake word or touchpad. iOS may require foreground access and unlocking. The Siri Shortcut remains available. Upstream mode restores ReGlass’s configured assistant and may require its own API key.")
            }

            #if NORAGLASS_LOCK_SCREEN_WIDGET
            Section("Lock Screen Voice") {
                Text("Add NoraGlass’s Nora shortcut widget while customizing your iPhone Lock Screen. Tap the widget in the editor and choose your existing Nora in Shortcut.")
                Text("Tap the widget to start Voice. iOS may ask you to unlock. Widget actions are separate from the glasses’ background trigger.")
                    .font(.footnote)
            }
            #endif

            Section {
                NavigationLink("Recordings", destination: LocalRecordingsView())
            } header: {
                Text("Local recording")
            } footer: {
                Text("Verify the Voice path on your device before enabling deliberate recording. Recording never starts with the Voice button.")
            }

            Section("Setup") {
                NavigationLink("Private Meta configuration", destination: MetaConfigurationView())
                Text("Test the on-screen Voice button first. Glasses setup can change the owner app and requires your explicit decision in the setup flow.")
                    .font(.footnote)
                Text("Install updates over the existing app. Delete App can remove saved identity and local data.")
                    .font(.footnote)
            }
        }
        .navigationTitle("NoraGlass")
    }
}

struct NoraGlassQuickControls: View {
    @ObservedObject private var router = ShortcutActionRouter.shared
    @ObservedObject private var recording = LocalRecordingController.shared
    @State private var showingSettings = false

    var body: some View {
        HStack {
            if recording.isRecording || recording.isPreparing {
                Button(role: .destructive) {
                    recording.stop(reason: "Recording saved from the persistent Stop control.")
                } label: {
                    Label(recording.isRecording ? "Stop Recording" : "Cancel Start", systemImage: "stop.circle.fill")
                }
                .accessibilityIdentifier("noraglass.recording.stop")
            }
            Button { router.testShortcut() } label: {
                Label("ChatGPT Voice", systemImage: "waveform.circle.fill")
            }
            .disabled(router.opening)
            .accessibilityIdentifier("noraglass.voice.start")
            Spacer()
            Button { showingSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("NoraGlass settings and handoff status")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.regularMaterial)
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                NoraGlassView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingSettings = false }
                        }
                    }
            }
        }
    }
}
