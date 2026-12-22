import OSLog
import SafariServices
import SwiftUI

/// Timings and error codes only. Never addresses, keys or titles.
nonisolated let log = Logger(subsystem: "com.matthewlyle.tinytunes", category: "phone")

let model = Model()

@main final class Phone: UIResponder, UIApplicationDelegate, UIWindowSceneDelegate {
    var window: UIWindow?

    /// iOS remembers the scene delegate an earlier build used. The first one was SwiftUI's, which opens to black and crashes on lock, so this takes its place.
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let c = NotificationCenter.default
        c.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: nil) { [weak self] n in
            nonisolated(unsafe) let s = n.object
            MainActor.assumeIsolated { if let s = s as? UIWindowScene { self?.open(s) } }
        }
        c.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { model.returned() } }
        return true
    }

    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler done: @escaping () -> Void) { model.downloads.woken(done) }

    private func open(_ s: UIWindowScene) {
        s.delegate = self
        let w = UIWindow(windowScene: s)
        w.overrideUserInterfaceStyle = .dark
        w.backgroundColor = .black
        w.tintColor = .white
        window = w
        model.window = w
        model.staged()
        w.makeKeyAndVisible()
    }
}

struct SignIn: View {
    let model: Model

    var body: some View {
        VStack(spacing: 14) {
            Text("tinytunes").font(.system(size: 44, weight: .bold, design: .rounded))
            Text(model.trouble ?? "Your albums, from your Plex server.").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { model.signIn() } label: { Text("Sign in with Plex").fontWeight(.semibold).frame(width: 220, height: 50).contentShape(.capsule) }
                .buttonStyle(.plain).foregroundStyle(.black).background(.white, in: .capsule).padding(.top, 18)
        }
        .fontDesign(.rounded).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }
}
