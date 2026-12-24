import AppKit
import SwiftUI

/// Checks run behind everything else, so they don't interrupt whoever is using the Mac.
private let quiet = ProcessInfo.processInfo.environment["TINYTUNES_QUIET"] != nil

final class Delegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = Model()
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Monorail"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = .black
        window.minSize = NSSize(width: 720, height: 560)
        window.isReleasedWhenClosed = false
        let stage = StageView(model: model)
        model.view = stage
        window.contentView = stage
        model.fill()
        retab()
        window.center()
        if settings === UserDefaults.standard { window.setFrameAutosaveName("main") }
        if quiet { window.orderBack(nil) } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model, window] e in
            if e.window === window { model.flight?.end() }
            // The page can't be seen well behind Settings, so a key there only closes it.
            if e.window === window, !e.modifierFlags.contains(.command), let s = SettingsWindow.open { s.close(); return nil }
            return e.window === window && model.key(e) ? nil : e
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [model, window] e in
            if e.window === window { model.flight?.end() }
            return e.window === window && SettingsWindow.open == nil && !model.searching && model.question == nil && model.view?.moment.gather == nil && model.view?.queue.takes(e) == true ? nil : e
        }
        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [model, window] e in if e.window === window, SettingsWindow.open == nil { model.scrolled(e) }; return e }
        if ProcessInfo.processInfo.environment["TINYTUNES_BENCH"] != nil { Bench.run(model, window) } else {
            model.updates.remind = { [model] in model.say(Notice(text: "An update is ready", button: "Restart") { model.updates.restart() }) }
            model.updates.start()
        }
    }

    func applicationWillTerminate(_ n: Notification) { model.player.quit() }
    func applicationDidBecomeActive(_ n: Notification) { model.returned(); model.updates.returned() }

    @objc func checkForUpdates() { if model.updates.isReady { showSettings(nil) } else { model.updates.check() } }
    @objc func showSettings(_ s: Any?) { SettingsWindow.show(model, quiet: quiet) }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if i.action == #selector(like) {
            i.title = model.player.song.map { model.isLiked($0.track) } == true ? "Unlike" : "Like"
            return model.player.song != nil
        }
        if i.action == #selector(checkForUpdates) { i.isHidden = !model.updates.canCheck; return true }
        return i.action != #selector(showSettings(_:)) || model.stage == .ready
    }

    /// Command and a number goes to a tab. A list without one opens from here too, on Home.
    func retab() {
        for i in NSApp.mainMenu?.item(withTitle: "View")?.submenu?.items ?? [] where i.action == #selector(tab(_:)) {
            i.keyEquivalent = Tab(rawValue: i.tag).flatMap(model.tabs.firstIndex).map { String($0 + 1) } ?? ""
            i.isHidden = !(Tab(rawValue: i.tag).map(model.filledTabs.contains) ?? true)
        }
    }

    @objc func tab(_ i: NSMenuItem) { Tab(rawValue: i.tag).map(model.go(to:)) }
    @objc func like() { model.likePlaying() }
    @objc func larger() { model.zoom(1) }
    @objc func smaller() { model.zoom(-1) }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }
}

func menu() -> NSMenu {
    let bar = NSMenu()
    func add(_ title: String, _ items: [(String, Selector, String)]) {
        let top = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu(title: title)
        for (n, (t, s, k)) in items.enumerated() { m.addItem(withTitle: t, action: s, keyEquivalent: k).tag = n }
        top.submenu = m
        bar.addItem(top)
    }
    add("Monorail", [("About Monorail", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("Check for Updates…", #selector(Delegate.checkForUpdates), ""), ("Settings…", #selector(Delegate.showSettings(_:)), ","), ("Hide tinytunes", #selector(NSApplication.hide(_:)), "h"), ("Quit tinytunes", #selector(NSApplication.terminate(_:)), "q")])
    add("View", Tab.allCases.map { ($0.name, #selector(Delegate.tab(_:)), "") } + [("Larger Covers", #selector(Delegate.larger), "+"), ("Smaller Covers", #selector(Delegate.smaller), "-")])
    add("Song", [("Like", #selector(Delegate.like), "l")])
    add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"), ("Zoom", #selector(NSWindow.performZoom(_:)), "")])
    return bar
}

let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.mainMenu = menu()
app.setActivationPolicy(quiet ? .accessory : .regular)
app.run()
