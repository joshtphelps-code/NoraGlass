import SwiftUI

@main
struct NoraGlassNativeApp: App {
    @StateObject private var audio = BluetoothAudio()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView(audio: audio)
                .task { audio.refresh() }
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
