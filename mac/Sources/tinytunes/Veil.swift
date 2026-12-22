import AppKit

/// Puts the main window out of focus while Settings is open. A click on it closes Settings.
final class Veil: NSView {
    private static let soft = 16.0, dark = CGColor(gray: 0, alpha: 0.5)
    private var turn = 0
    private(set) var on = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputRadiusKey: 0])!
        f.name = "blur"
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency { layer!.backgroundFilters = [f] }
        layer!.backgroundColor = .clear
        layer!.masksToBounds = true
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ on: Bool, moving: Bool = true) {
        guard on != self.on else { return }
        self.on = on
        turn += 1
        let mine = turn, l = layer!, time = on ? 0.35 : 0.28
        // Turned around part way, it carries on from where it is.
        let was = isHidden ? nil : l.presentation()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in if let self, mine == self.turn, !on { self.isHidden = true } }
        isHidden = false
        for (key, from, to) in [("backgroundColor", was?.backgroundColor ?? .clear, on ? Self.dark : .clear), ("backgroundFilters.blur.inputRadius", was?.value(forKeyPath: "backgroundFilters.blur.inputRadius") ?? (on ? 0 : Self.soft), on ? Self.soft : 0)] as [(String, Any, Any)] {
            l.setValue(to, forKeyPath: key)
            guard moving else { continue }
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = from
            a.toValue = to
            a.duration = time * slow
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
            a.fillMode = .backwards
            l.add(a, forKey: key)
        }
        CATransaction.commit()
    }

    override func mouseDown(with e: NSEvent) { SettingsWindow.open?.close() }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}
