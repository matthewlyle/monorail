import AppKit

/// Said by VoiceOver, when it's on.
func announce(_ s: String) {
    announced?(s)
    guard let w = NSApp.mainWindow else { return }
    NSAccessibility.post(element: w, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
var announced: ((String) -> Void)?

/// Something drawn as layers, for VoiceOver. AppKit doesn't hold on to these, so whoever makes one keeps it, or VoiceOver finds nothing there.
nonisolated final class Spoken: NSAccessibilityElement {
    nonisolated(unsafe) var label: @MainActor () -> String = { "" }, place: @MainActor () -> CGRect = { .zero }
    nonisolated(unsafe) var act: @MainActor () -> Void = {}, menu: (@MainActor () -> NSMenu?)?
    /// Moves the ring here, which also scrolls it into view.
    nonisolated(unsafe) var pick: (@MainActor () -> Void)?, isPicked: @MainActor () -> Bool = { false }
    nonisolated(unsafe) var more: [(String, @MainActor () -> Void)] = []

    @MainActor convenience init(_ parent: NSView) {
        self.init()
        setAccessibilityRole(.button)
        setAccessibilityParent(parent)
        setAccessibilityEnabled(true)
    }

    @MainActor func offer(_ name: String, _ f: @escaping @MainActor () -> Void) { more.append((name, f)) }

    override func accessibilityLabel() -> String? { let f = label; return MainActor.assumeIsolated { f() } }
    override func accessibilityFrame() -> NSRect { let f = place; return MainActor.assumeIsolated { f() } }
    override func accessibilityPerformPress() -> Bool { let f = act; MainActor.assumeIsolated { f() }; return true }
    override func isAccessibilityFocused() -> Bool { let f = isPicked; return MainActor.assumeIsolated { f() } }
    override func setAccessibilityFocused(_ on: Bool) { if on, let f = pick { MainActor.assumeIsolated { f() } } }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu else { return false }
        let place = place
        return MainActor.assumeIsolated {
            guard let m = menu() else { return false }
            let p = place()
            // A menu holds up everything until it closes, and VoiceOver is waiting for this answer.
            Task { m.popUp(positioning: nil, at: CGPoint(x: p.midX, y: p.midY), in: nil) }
            return true
        }
    }
    override func isAccessibilitySelectorAllowed(_ s: Selector) -> Bool {
        s == #selector(accessibilityPerformShowMenu) ? menu != nil : super.isAccessibilitySelectorAllowed(s)
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        more.map { n, f in NSAccessibilityCustomAction(name: n) { MainActor.assumeIsolated { f() }; return true } }
    }
}
