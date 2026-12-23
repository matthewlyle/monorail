import CoreSpotlight
import Intents
import OSLog
import SafariServices
import SwiftUI

/// Timings and error codes only. Never addresses, keys or titles.
nonisolated let log = Logger(subsystem: "com.matthewlyle.tinytunes", category: "phone")

let model = Model()

@main final class Phone: UIResponder, UIApplicationDelegate {
    private let door = Door()

    /// iOS remembers the scene delegate an earlier build used. The first one was SwiftUI's, which opens to black and crashes on lock, so this takes its place.
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        model.opened()
        let c = NotificationCenter.default
        c.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: nil) { [weak self] n in
            nonisolated(unsafe) let s = n.object
            MainActor.assumeIsolated { if let s = s as? UIWindowScene { self?.open(s) } }
        }
        c.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { model.returned(); model.lock?.changed(); Request.ask() } }
        c.addObserver(forName: UIContentSizeCategory.didChangeNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { model.resized() } }
        return true
    }

    func application(_ a: UIApplication, handleEventsForBackgroundURLSession id: String, completionHandler done: @escaping () -> Void) { model.downloads.woken(done) }

    func application(_ a: UIApplication, handlerFor i: INIntent) -> Any? { i is INPlayMediaIntent ? Request() : nil }

    /// A speaker carries on, and its Lock Screen buttons still work. Only the server's dashboard has to know.
    func applicationWillTerminate(_ a: UIApplication) {
        model.widgets.stop()
        _ = try? model.engine.now("playing", ["quitting": true]) as Bool
    }

    private func open(_ s: UIWindowScene) {
        if !(s.delegate is Door) { s.delegate = door }
        let w = UIWindow(windowScene: s)
        w.overrideUserInterfaceStyle = .dark
        w.backgroundColor = .black
        w.tintColor = .white
        (s.delegate as? Door)?.window = w
        model.window = w
        model.staged()
        w.makeKeyAndVisible()
    }
}

/// Where links from the Lock Screen come in, and what's picked in Spotlight.
@objc(Door) final class Door: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ s: UIScene, willConnectTo n: UISceneSession, options o: UIScene.ConnectionOptions) {
        follow(o.urlContexts)
        o.userActivities.forEach(follow)
    }
    func scene(_ s: UIScene, openURLContexts l: Set<UIOpenURLContext>) { follow(l) }
    func scene(_ s: UIScene, continue a: NSUserActivity) { follow(a) }
    private func follow(_ a: NSUserActivity) {
        if a.activityType == CSSearchableItemActionType, let id = a.userInfo?[CSSearchableItemActivityIdentifier] as? String { Task { await model.open(found: id) } }
        if a.activityType == CSQueryContinuationActionType, let t = a.userInfo?[CSSearchQueryString] as? String { Task { await model.search(t) } }
    }
    private func follow(_ l: Set<UIOpenURLContext>) {
        guard let u = l.first?.url, u.scheme == "tinytunes", u.host() == "album" else { return }
        Task { await model.open(album: u.lastPathComponent) }
    }
}

struct SignIn: View {
    let model: Model

    var body: some View {
        VStack(spacing: 14) {
            Text("tinytunes").font(.system(size: Type.points(44), weight: .bold, design: .rounded))
            Text(model.trouble ?? "Your albums, from your Plex server.").font(.system(size: Type.points(17))).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { model.signIn() } label: { Text("Sign in with Plex").font(.system(size: Type.points(17), weight: .semibold)).padding(.horizontal, 36).frame(minHeight: 28 + Type.tall(22, 17)).contentShape(.capsule) }
                .buttonStyle(.plain).foregroundStyle(.black).background(.white, in: .capsule).padding(.top, 18)
        }
        .fontDesign(.rounded).padding(28).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black)
    }
}
