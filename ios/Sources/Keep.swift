import UIKit

/// Downloads what Room shows. It says how far it is and fills as songs arrive, and stays full once they're all here.
final class KeepButton: UIButton {
    static let high: CGFloat = 32
    private let pill = UIView(), under = Words(), fill = UIView(), over = Words()
    private var record: Record?, seen: Downloads.State?, settled = false, settling: Task<Void, Never>?
    private var amount: CGFloat = 0 { didSet { if amount != oldValue { setNeedsLayout() } } }
    /// How wide it is with its words.
    private(set) var wide = KeepButton.high
    /// From 0, with its words, to 1, only its icon.
    var small: CGFloat = 0 { didSet { if small != oldValue { setNeedsLayout() } } }
    /// It needs another width.
    var grew: () -> Void = {}
    /// Everything has just arrived.
    var arrived: () -> Void = {}

    init() {
        super.init(frame: .zero)
        pill.isUserInteractionEnabled = false
        pill.clipsToBounds = true
        pill.layer.cornerRadius = Self.high / 2
        fill.clipsToBounds = true
        for v in [under, fill] { pill.addSubview(v) }
        fill.addSubview(over)
        addSubview(pill)
        addAction(UIAction { [weak self] _ in
            guard let r = self?.record, model.downloads.state(r) == .none else { return }
            Touch.tap()
            model.downloads.keep(r)
            announce("Downloading")
        }, for: .touchUpInside)
        configurationUpdateHandler = { [weak self] b in spring(b.isHighlighted ? 0.12 : 0.34, 0.2) { self?.pill.transform = b.isHighlighted ? CGAffineTransform(scaleX: 0.9, y: 0.9) : .identity } }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ r: Record, _ c: Colours) {
        let ink = UIColor(c.ink)
        pill.backgroundColor = ink.withAlphaComponent(0.16)
        fill.backgroundColor = ink
        under.colour = ink
        over.colour = c.tone == "light" ? .white : .black
        if record != r {
            record = r
            seen = nil
            settling?.cancel()
        }
        update()
    }

    override func updateProperties() { super.updateProperties(); update() }

    private func update() {
        guard let r = record else { return }
        let s = model.downloads.state(r), first = seen == nil, new = seen != s, was = seen
        seen = s
        let p: CGFloat = switch s { case .none: 0; case .done: 1; default: model.downloads.progress(r) }
        if first { UIView.performWithoutAnimation { amount = p; layoutIfNeeded() } } else if p != amount {
            UIView.animate(withDuration: p < amount || model.calm ? 0.2 : 0.3, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) { self.amount = p; self.layoutIfNeeded() }
        }
        guard new else { return }
        settling?.cancel()
        settled = s == .done && (first || was == Downloads.State.none)
        write(s, moving: !first)
        menu = s == .none ? nil : UIMenu(children: Model.keeping(r))
        showsMenuAsPrimaryAction = s != .none
        accessibilityLabel = switch s { case .none: "Download"; case .done: "Downloaded"; case .going: "Downloading"; case .waiting: model.downloads.needsWiFi ? "Waiting for Wi-Fi" : "Waiting"; case .stuck: "Some songs couldn't be downloaded"; case .full: "No space left" }
        largeContentTitle = accessibilityLabel
        largeContentImage = UIImage(systemName: "arrow.down")
        if !first, s == .stuck || s == .full { Touch.no() }
        accessibilityValue = if case .going = s { "\(Int(p * 100)) percent" } else { nil }
        guard s == .done, !first, was != Downloads.State.none else { return }
        if !model.calm { pill.layer.spring("transform.scale", 0.86, 1, time: 0.55, bounce: 0.45) }
        Touch.done()
        announce("Downloaded \(r.title)")
        arrived()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.9 * slow))
            guard !Task.isCancelled, let self else { return }
            settled = true
            write(.done, moving: true)
        }
    }

    private func write(_ s: Downloads.State, moving: Bool) {
        let (icon, text): (String, String) = switch s {
        case .none: ("arrow.down", "Download")
        case .going(let n, let all): ("arrow.down", "\(min(n + 1, all).formatted()) of \(all.formatted())")
        case .waiting: model.downloads.needsWiFi ? ("wifi", "Waiting for Wi-Fi") : ("wifi.slash", "Waiting")
        case .stuck: ("arrow.clockwise", "Try again")
        case .full: ("exclamationmark", "No space left")
        case .done: (settled ? "arrow.down" : "checkmark", "Downloaded")
        }
        // Counting up never changes the width.
        let longest = if case .going(_, let all) = s { Words.width("\(all.formatted()) of \(all.formatted())".map { $0.isNumber ? "0" : String($0) }.joined()) } else { Words.width(text) }
        let w = longest + 48
        for l in [under, over] { l.put(icon, text, moving: moving) }
        guard w != wide else { return }
        wide = w
        if moving, window != nil { spring(0.42, 0.16) { self.grew(); self.layoutIfNeeded() } } else { grew() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = CGRect(x: 0, y: 0, width: bounds.width, height: Self.high)
        pill.bounds = b
        pill.center = CGPoint(x: bounds.midX, y: bounds.midY)
        fill.frame = CGRect(x: 0, y: 0, width: b.width * amount, height: b.height)
        for l in [under, over] {
            l.small = small
            l.frame = b
        }
    }

    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { bounds.insetBy(dx: -6, dy: -2).contains(p) }

    /// An icon and what's beside it. There are two: one on the button, and one on the part that's filled.
    private final class Words: UIView {
        /// It keeps its size, like the buttons around it. Holding it with large text shows it larger.
        private static let font = UIFont(descriptor: UIFont.digits(15, .semibold).fontDescriptor, size: 15)
        private let row = UIView()
        private var icon = UIImageView(), text = label(Words.font)
        private var shown = ""
        var small: CGFloat = 0 { didSet { if small != oldValue { setNeedsLayout() } } }
        var colour = UIColor.white { didSet { icon.tintColor = colour; text.textColor = colour } }

        init() {
            super.init(frame: .zero)
            addSubview(row)
            for v in [icon, text] { row.addSubview(v) }
        }
        required init?(coder: NSCoder) { fatalError() }

        static func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }

        func put(_ i: String, _ t: String, moving: Bool) {
            let image = UIImage(systemName: i, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)), new = i != shown
            shown = i
            guard moving, new else {
                icon.image = image
                let f = { [self] in text.text = t }
                if moving { UIView.transition(with: text, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction], animations: f) } else { f() }
                return setNeedsLayout()
            }
            // The new ones start where they belong, so only the button's width moves them.
            let old: [UIView] = [icon, text]
            (icon, text) = (UIImageView(image: image), label(Words.font))
            text.text = t
            (icon.tintColor, text.textColor) = (colour, colour)
            UIView.performWithoutAnimation {
                for v in [icon, text] { row.addSubview(v) }
                layoutSubviews()
            }
            for v in [icon, text] { v.layer.fade(from: 0, to: 1, 0.2, after: 0.1) }
            if !model.calm { icon.layer.spring("transform.scale", 0.4, 1, time: 0.4, bounce: 0.4, after: 0.1) }
            UIView.animate(withDuration: 0.1 * slow) { for v in old { v.alpha = 0 } } completion: { _ in for v in old { v.removeFromSuperview() } }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let t = text.text ?? "", w = t.isEmpty ? 0 : Words.width(t), all = w == 0 ? 16 : 22 + w, h = bounds.height
            row.frame = bounds
            // Shrinking, the icon ends up in the middle and the words are gone.
            let x = (bounds.width - all) / 2 * (1 - small) + (bounds.width - 16) / 2 * small, size = icon.image?.size ?? .zero
            icon.bounds.size = size
            icon.center = CGPoint(x: x + 8, y: h / 2)
            text.frame = CGRect(x: x + 22, y: 0, width: w, height: h)
            text.alpha = max(0, 1 - small * 2)
        }
    }
}

/// The small heart on a song you like.
final class LikeMark: UIView {
    static let side: CGFloat = 16
    private let icon = UIImageView(image: UIImage(systemName: "heart.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
    /// Nil where every song is one you like.
    var track: Track? { didSet { if track != oldValue { update(false); setNeedsUpdateProperties() } } }
    var colour = UIColor.white { didSet { icon.tintColor = colour } }
    var changed: () -> Void = {}

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isUserInteractionEnabled = false
        isHidden = true
        icon.contentMode = .center
        icon.frame = bounds
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateProperties() { super.updateProperties(); update(true) }

    private func update(_ moves: Bool) {
        let on = track.map(model.isLiked) ?? false
        guard on == isHidden else { return }
        isHidden = !on
        changed()
        guard moves, on, window != nil else { return }
        if model.calm { layer.fade(from: 0, to: 1, 0.18) } else { icon.layer.spring("transform.scale", 0.3, 1, time: 0.5, bounce: 0.45) }
    }
}

/// Whether one song is on this phone, or on its way.
final class SongMark: UIView {
    static let side: CGFloat = 17
    private let icon = UIImageView(), spinner = Spinner()
    /// Nil when there's nothing to say about it.
    var track: Track? { didSet { if track != oldValue { update(); setNeedsUpdateProperties() } } }
    var colour = UIColor.white { didSet { icon.tintColor = colour; spinner.colour = colour } }
    /// The row shows that it's coming in its own way.
    var spins = true
    /// Off where everything is a download anyway.
    var saysHere = true { didSet { if saysHere != oldValue { update() } } }
    private(set) var now = Downloads.Mark.none
    /// It takes up room, or stopped doing so.
    var changed: () -> Void = {}

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isUserInteractionEnabled = false
        isHidden = true
        icon.contentMode = .center
        for v in [icon, spinner] { v.frame = bounds; addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateProperties() { super.updateProperties(); update() }

    private func update() {
        now = track.map(model.downloads.mark) ?? .none
        let name: String? = switch now {
        case .none, .coming: nil
        case .here: saysHere ? "arrow.down.circle.fill" : nil
        case .waiting: model.downloads.needsWiFi ? "wifi" : "wifi.slash"
        case .stuck: "exclamationmark.arrow.circlepath"
        case .full: "exclamationmark.circle"
        }
        icon.image = name.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: now == .here ? 15 : 12, weight: .semibold)) }
        spinner.isHidden = now != .coming || !spins
        let hide = name == nil && spinner.isHidden
        if hide != isHidden { isHidden = hide; changed() }
    }

    /// For VoiceOver.
    var words: String? {
        switch now {
        case .none: nil
        case .coming: "Downloading"
        case .waiting: model.downloads.needsWiFi ? "Waiting for Wi-Fi" : "Waiting"
        case .stuck: "Couldn't be downloaded"
        case .full: "No space left"
        case .here: saysHere ? "Downloaded" : nil
        }
    }
}

/// A small ring that turns while a song arrives.
final class Spinner: UIView {
    private let ring = CAShapeLayer(), arc = CAShapeLayer()
    var colour = UIColor.white { didSet { ring.strokeColor = colour.withAlphaComponent(0.25).cgColor; arc.strokeColor = colour.cgColor } }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 17, height: 17))
        isUserInteractionEnabled = false
        for (l, end) in [(ring, 1.0), (arc, 0.25)] {
            l.frame = bounds
            l.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 1.7, dy: 1.7)).cgPath
            l.fillColor = nil
            l.lineWidth = 2.4
            l.lineCap = .round
            l.strokeEnd = end
            layer.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Leaving the screen removes the movement, so it starts again on return.
    override func didMoveToWindow() { super.didMoveToWindow(); go() }
    override var isHidden: Bool { didSet { if isHidden != oldValue { go() } } }

    private func go() {
        arc.removeAnimation(forKey: "turn")
        guard window != nil, !isHidden, !model.calm else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.toValue = 2 * Double.pi
        a.duration = 0.9
        a.repeatCount = .infinity
        arc.add(a, forKey: "turn")
    }
}

extension UIView {
    /// A ring of light that spreads out from a point, under `above`.
    func ripple(from p: CGPoint, _ ink: UIColor, under above: UIView) {
        guard !model.calm else { return }
        let g = CAGradientLayer()
        g.type = .radial
        g.colors = [UIColor.clear, .clear, ink, .clear].map { $0 === UIColor.clear ? ink.withAlphaComponent(0).cgColor : $0.cgColor }
        g.locations = [0, 0.66, 0.88, 1]
        g.startPoint = CGPoint(x: 0.5, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 1)
        g.bounds = CGRect(x: 0, y: 0, width: 260, height: 260)
        g.position = p
        g.opacity = 0
        layer.insertSublayer(g, below: above.layer)
        let grow = CABasicAnimation(keyPath: "transform.scale"), go = CABasicAnimation(keyPath: "opacity"), both = CAAnimationGroup()
        (grow.fromValue, grow.toValue) = (0.1, 4.4)
        (go.fromValue, go.toValue) = (0.55, 0)
        both.animations = [grow, go]
        both.duration = 1.1 * slow
        both.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.6, 0.3, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { g.removeFromSuperlayer() }
        g.add(both, forKey: "spread")
        CATransaction.commit()
    }

    /// A shine that crosses it once.
    func shine() {
        guard !model.calm else { return }
        let g = CAGradientLayer(), w = bounds.width, move = CABasicAnimation(keyPath: "position.x")
        g.colors = [0, 0.69, 0].map { UIColor(white: 1, alpha: $0).cgColor }
        g.locations = [0.42, 0.5, 0.58]
        g.startPoint = CGPoint(x: 0, y: 0.3)
        g.endPoint = CGPoint(x: 1, y: 0.7)
        g.bounds = CGRect(x: 0, y: 0, width: w * 1.8, height: bounds.height)
        g.position = CGPoint(x: -w, y: bounds.midY)
        layer.addSublayer(g)
        (move.fromValue, move.toValue) = (-w * 0.6, w * 1.6)
        move.duration = 0.8 * slow
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { g.removeFromSuperlayer() }
        g.add(move, forKey: "shine")
        CATransaction.commit()
    }
}

/// The end of the Radio button. It downloads the radio, with a ring that fills as songs arrive, and turns solid once they're all here.
final class RadioKeepButton: UIButton {
    static let wide: CGFloat = 48
    private static let side: CGFloat = 26
    private let disc = UIView(), icon = UIImageView(), ring = CAShapeLayer(), arc = CAShapeLayer(), line = UIView()
    private var artist: String?, seen: Downloads.State?, name = ""
    /// There's nothing it can do: it isn't downloaded, and there's no connection.
    private(set) var idle = false
    var changed: () -> Void = {}

    init() {
        super.init(frame: .zero)
        let b = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        for v in [line, disc] { v.isUserInteractionEnabled = false; addSubview(v) }
        line.backgroundColor = UIColor(white: 1, alpha: 0.22)
        disc.bounds = b
        disc.layer.cornerRadius = Self.side / 2
        for (l, c) in [(ring, 0.25), (arc, 1.0)] {
            l.frame = b
            l.path = UIBezierPath(arcCenter: CGPoint(x: b.midX, y: b.midY), radius: Self.side / 2 - 1.5, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: true).cgPath
            l.fillColor = nil
            l.lineWidth = 2.5
            l.lineCap = .round
            l.strokeColor = UIColor(white: 1, alpha: c).cgColor
            l.opacity = 0
            disc.layer.addSublayer(l)
        }
        arc.strokeEnd = 0
        icon.frame = b
        icon.contentMode = .center
        disc.addSubview(icon)
        showsLargeContentViewer = true
        largeContentImage = UIImage(systemName: "arrow.down")
        menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] f in f(self?.artist.map { Model.keeping(radio: $0, tile: true) } ?? []) }])
        addAction(UIAction { [weak self] _ in
            guard let a = self?.artist, model.downloads.state(radio: a) == .none else { return }
            model.download(radio: a, shown: true)
        }, for: .touchUpInside)
        configurationUpdateHandler = { [weak self] b in spring(b.isHighlighted ? 0.12 : 0.34, 0.2) { self?.disc.transform = b.isHighlighted ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity } }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ a: String) {
        if artist != a { (artist, seen) = (a, nil) }
        update()
    }

    override func updateProperties() { super.updateProperties(); update() }

    private func update() {
        guard let a = artist else { return }
        let d = model.downloads, s = d.state(radio: a), begins = d.isPicking(radio: a), first = seen == nil, was = seen
        let p = d.progress(radio: a), busy = begins || s != .none && s != .done
        seen = s
        let image = switch s {
        case .waiting: d.needsWiFi ? "wifi" : "wifi.slash"
        case .stuck: "arrow.clockwise"
        case .full: "exclamationmark"
        default: "arrow.down"
        }
        if image != name {
            name = image
            icon.image = UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: image.hasPrefix("wifi") ? 11 : 14, weight: .semibold))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(first)
        for l in [ring, arc] { l.opacity = busy ? 1 : 0 }
        arc.strokeEnd = begins || s == .none ? 0 : p
        CATransaction.commit()
        let full = s == .done && !begins
        disc.backgroundColor = full ? .white : .clear
        icon.tintColor = full ? .black : .white
        showsMenuAsPrimaryAction = s != .none
        isContextMenuInteractionEnabled = s != .none
        isEnabled = !(begins && s == .none)
        accessibilityLabel = switch s {
        case .none: begins ? "Downloading radio" : "Download radio"
        case .done: "Radio downloaded"
        case .going: "Downloading radio"
        case .waiting: d.needsWiFi ? "Radio, waiting for Wi-Fi" : "Radio, waiting"
        case .stuck: "Some of the radio's songs couldn't be downloaded"
        case .full: "Radio, no space left"
        }
        accessibilityValue = if case .going(let n, let all) = s { "\(n) of \(all) songs" } else { nil }
        largeContentTitle = accessibilityLabel
        let none = s == .none && !begins && model.offline
        if none != idle { idle = none; changed() }
        guard !first, was != s else { return }
        if s == .stuck || s == .full { Touch.no() }
        if s == .done, was != Downloads.State.none {
            if !model.calm { disc.layer.spring("transform.scale", 0.7, 1, time: 0.55, bounce: 0.45) }
            Touch.done()
            announce("Downloaded \(a) radio")
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        line.frame = CGRect(x: 0, y: bounds.midY - 11, width: 1, height: 22)
        disc.center = CGPoint(x: bounds.midX - 1.5, y: bounds.midY)
    }
}
