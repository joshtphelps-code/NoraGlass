import SwiftUI

@main
struct NoraGlassNativeApp: App {
    @StateObject private var connection = GlassesConnection()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HomeView(connection: connection)
                .task { connection.configure() }
                .onOpenURL { url in
                    Task { await connection.handleCallback(url) }
                }
                .onChange(of: phase) { _, value in
                    switch value {
                    case .active:
                        connection.refreshStatus()
                    case .background:
                        connection.stopSession()
                    default:
                        break
                    }
                }
        }
    }
}
