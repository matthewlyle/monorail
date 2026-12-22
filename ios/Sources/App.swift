import SwiftUI

@main struct TinytunesApp: App {
    @State private var phone = Phone()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                switch phone.stage {
                case .ready: Records()
                default: SignIn()
                }
            }
            .environment(phone)
            .fontDesign(.rounded)
            .preferredColorScheme(.dark)
            .onChange(of: phase) { if phase == .active { phone.returned() } }
        }
    }
}
