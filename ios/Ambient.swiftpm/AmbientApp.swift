import SwiftUI
import UIKit

@main
struct AmbientApp: App {
    @StateObject private var engine = AmbientEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                // A display, not a phone screen: never dim or lock while open.
                UIApplication.shared.isIdleTimerDisabled = true
                engine.start()
            case .background:
                engine.stop()
            default:
                break
            }
        }
    }
}
