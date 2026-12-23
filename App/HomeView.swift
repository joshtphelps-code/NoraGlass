import AVKit
import NoraNativeCore
import SwiftUI
import UIKit

struct HomeView: View {
    @ObservedObject var audio: BluetoothAudio
    @ObservedObject var voice: VoiceLauncher
    @ObservedObject var control: GlassesControl
    @AppStorage("shortcutName") private var shortcutName = "Nora"
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { Task { await voice.open() } } label: {
                        Label("Start Nora Voice", systemImage: "waveform")
                            .font(.headline)
                            .padding(.vertical, 8)
                    }
                    .disabled(voice.isBusy || audio.isRecording || audio.isBusy
                              || AppLinks.shortcut(named: shortcutName) == nil)
                    TextField("Shortcut name", text: $shortcutName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let status = voice.status {
                        Text(status).font(.footnote)
                    }
                } header: {
                    Text("ChatGPT Voice")
                } footer: {
                    Text("Opens your existing Nora shortcut. ChatGPT chooses its audio route; confirm the reply through your glasses there.")
                }

                Section {
                    NavigationLink {
                        GlassesControlView(control: control)
                    } label: {
                        Label("Glasses controls", systemImage: "eyeglasses")
                    }
                    LabeledContent("Control connection", value: control.isConnected ? "Connected" : "Not connected")
                    Text(control.activationStatus).font(.footnote)
                } footer: {
                    Text("Set up an authenticated control connection to receive button and assistant activation events. Headset audio pairing alone does not provide these events.")
                }

                Section {
                    LabeledContent("Audio output", value: audio.outputText)
                    LabeledContent("Microphone route", value: audio.inputText)
                    HStack {
                        Label("Choose audio output", systemImage: "airplay.audio")
                        Spacer()
                        AudioOutputPicker()
                            .frame(width: 44, height: 44)
                    }
                    Button("Refresh audio status") { audio.refresh() }
                        .disabled(audio.isBusy)
                    Button {
                        audio.playTestSound()
                    } label: {
                        Label("Play test sound", systemImage: "speaker.wave.2")
                    }
                    .disabled(audio.isBusy || audio.isRecording || audio.isPlaying)
                    if audio.isPlaying {
                        Button("Stop playback") { audio.stopAudio() }
                    }
                    Text(audio.status).font(.footnote)
                } header: {
                    Text("Glasses audio")
                } footer: {
                    Text("Keep the glasses paired in iPhone Bluetooth settings. Choose them in Control Center if they are absent from the output picker. Route status describes this app, not a test of ChatGPT's microphone.")
                }

                Section {
                    if audio.isRecording {
                        Label("Recording · \(Int(audio.elapsed)) seconds", systemImage: "record.circle.fill")
                            .foregroundStyle(.red)
                            .monospacedDigit()
                        Button("Stop and save", role: .destructive) { audio.stopRecording() }
                    } else {
                        Button {
                            Task { await audio.startRecording() }
                        } label: {
                            Label("Record with glasses microphone", systemImage: "mic")
                        }
                        .disabled(audio.isBusy || audio.isPlaying)
                    }
                    if audio.hasRecording {
                        Text("Latest clip · \(audio.recordingDurationText)")
                            .font(.footnote)
                        Button {
                            audio.playLastRecording()
                        } label: {
                            Label("Play latest recording", systemImage: "play.fill")
                        }
                        .disabled(audio.isBusy || audio.isPlaying || audio.isRecording)
                        Button("Delete latest recording", role: .destructive) {
                            confirmingDelete = true
                        }
                        .disabled(audio.isBusy || audio.isRecording || audio.isPlaying)
                    }
                } header: {
                    Text("Local recording")
                } footer: {
                    Text("Starts only when you tap Record and allow microphone access. Requires a Bluetooth headset microphone; it will not silently use the iPhone microphone. Stops after five minutes or when you leave the app. A saved new clip replaces the previous clip. Audio stays on this iPhone.")
                }

                Section {
                    Text("Button activation needs a connected control session and NoraGlass visible on the unlocked iPhone. Background events appear here when you return; this build opens Voice only in the foreground.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    LabeledContent("App version", value: appVersion)
                    Link("Source and licenses", destination: URL(string: "https://github.com/joshtphelps-code/NoraGlass/tree/native-sdk-probe")!)
                }
            }
            .navigationTitle("NoraGlass Native")
            .confirmationDialog("Delete the latest recording?", isPresented: $confirmingDelete) {
                Button("Delete recording", role: .destructive) { audio.deleteLastRecording() }
            }
        }
    }

    private var appVersion: String {
        let info = Bundle.main
        return "\(info.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(info.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))"
    }

}

private struct AudioOutputPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = .systemBlue
        picker.accessibilityLabel = "Choose audio output"
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
