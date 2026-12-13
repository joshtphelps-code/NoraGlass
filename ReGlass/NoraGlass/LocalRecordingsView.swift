import SwiftUI

/// Recording is a separate, deliberate action. No glasses gesture starts it in this prototype.
struct LocalRecordingsView: View {
    @ObservedObject private var recording = LocalRecordingController.shared
    @AppStorage("noraglass.recording.voicePathVerified") private var voicePathVerified = false
    @State private var confirmStart = false
    @State private var deleting: LocalRecordingController.Recording?

    var body: some View {
        List {
            Section {
                Toggle("I tested ChatGPT Voice on my iPhone", isOn: $voicePathVerified)
                    .disabled(recording.isRecording || recording.isPreparing)
                Text("Test the Nora button and your glasses first. This switch records your confirmation; it does not verify the device automatically.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Label(recording.status, systemImage: recording.isRecording ? "record.circle.fill" : "mic.slash")
                    .foregroundStyle(recording.isRecording ? Color.red : Color.primary)
                    .accessibilityAddTraits(.updatesFrequently)
                if let startedAt = recording.startedAt {
                    Text(startedAt, style: .timer)
                        .monospacedDigit()
                        .accessibilityLabel("Recording duration")
                }
                if recording.isRecording || recording.isPreparing {
                    Button(recording.isPreparing ? "Cancel Start" : "Stop and Save", role: .destructive) {
                        recording.stop(reason: recording.isPreparing ? "Start canceled." : "Recording saved.")
                    }
                } else {
                    Button("Start Recording", systemImage: "record.circle") { confirmStart = true }
                        .disabled(!voicePathVerified)
                }
                if let problem = recording.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("iPhone microphone")
            } footer: {
                Text("End ChatGPT Voice first. Start and stop sounds accompany each recording. Keep NoraGlass on screen: leaving the app, locking the iPhone, an interruption, or disconnecting the glasses stops and saves it. Recording never resumes automatically; each session stops after one hour.")
            }

            Section {
                if recording.recordings.isEmpty {
                    Text("No saved recordings.").foregroundStyle(.secondary)
                }
                ForEach(recording.recordings) { item in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.date, format: .dateTime.year().month().day().hour().minute().second())
                            .font(.headline)
                        Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button(recording.playingID == item.id ? "Stop Playback" : "Play",
                                   systemImage: recording.playingID == item.id ? "stop.fill" : "play.fill") {
                                Task { await recording.play(item) }
                            }
                            ShareLink(item: item.url) { Label("Export", systemImage: "square.and.arrow.up") }
                            Spacer()
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
                                .labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .disabled(recording.isRecording || recording.isPreparing)
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Saved on this iPhone")
            } footer: {
                Text("Files use iOS data protection and are excluded from backup and iCloud sync. No automatic upload. Export shares the file only when you select a destination. Deleting permanently removes the local file.")
            }
        }
        .navigationTitle("Local Recordings")
        .navigationBarTitleDisplayMode(.inline)
        .task { recording.reload() }
        .alert("Start an authorized recording?", isPresented: $confirmStart) {
            Button("Cancel", role: .cancel) {}
            Button("I Have Permission — Record") {
                Task { await recording.start(authorizedForThisSession: true) }
            }
        } message: {
            Text("Confirm that you are authorized to record everyone who may be heard, and that ChatGPT Voice and other microphone apps have ended. NoraGlass records the iPhone microphone, not a verified glasses microphone. You will hear a start sound before capture begins.")
        }
        .alert("Delete this recording permanently?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Cancel", role: .cancel) { deleting = nil }
                Button("Delete", role: .destructive) {
                    if let deleting { recording.delete(deleting) }
                    deleting = nil
                }
            } message: {
                Text("Export a copy first if you want to keep it.")
            }
    }
}
