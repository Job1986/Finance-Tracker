import SwiftUI

@main
struct FilmSimulatorApp: App {
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .environmentObject(settings)
        }
    }
}
