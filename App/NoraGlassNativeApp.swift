import SwiftUI

@main
struct NoraGlassNativeApp: App {
    @StateObject private var audio: BluetoothAudio
    @StateObject private var voice: VoiceLauncher
    @StateObject private var control = GlassesControl()
    @Environment(\.scenePhase) private var phase

    init() {
        let audio = BluetoothAudio()
        _audio = StateObject(wrappedValue: audio)
        _voice = StateObject(wrappedValue: VoiceLauncher(audio: audio))
    }

    var body: some Scene {
        WindowGroup {
            HomeView(audio: audio, voice: voice, control: control)
                .task {
                    audio.refresh()
                    control.onActivation = { [weak voice] source in
                        await voice?.open(from: source)
                    }
                }
                .onChange(of: phase) { _, value in
                    switch value {
                    case .active:
                        audio.refresh()
                    case .background:
                        audio.stopForBackground()
                    default:
                        break
                    }
                }
        }
    }
}
