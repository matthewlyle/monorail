import SwiftUI

let grey = UIColor(white: 0.67, alpha: 1), coverCorner: CGFloat = 6

extension UIFont {
    static func round(_ size: CGFloat, _ weight: Weight = .regular, upTo most: CGFloat = .infinity) -> UIFont {
        let size = Type.points(size, upTo: most)
        let f = systemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? f
    }
    /// Digits that don't jump about.
    static func digits(_ size: CGFloat, _ weight: Weight = .regular) -> UIFont {
        let f = round(size, weight)
        return UIFont(descriptor: f.fontDescriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]]), size: f.pointSize)
    }
}

func label(_ font: UIFont, _ colour: UIColor = .white, lines: Int = 1) -> UILabel {
    let l = UILabel()
    l.font = font
    l.textColor = colour
    l.numberOfLines = lines
    return l
}

func clock(_ s: Double) -> String {
    let n = Int(s)
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
}

/// Springs from the mockups, for UIKit.
func spring(_ time: Double, _ bounce: CGFloat = 0, after: Double = 0, _ f: @escaping () -> Void, done: @escaping () -> Void = {}) {
    if model.calm { return UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: f) { _ in done() } }
    UIView.animate(springDuration: time * slow, bounce: bounce, delay: after, options: [.beginFromCurrentState, .allowUserInteraction], animations: f) { _ in done() }
}

/// One cover. Until it loads, its own main colour holds the space.
final class CoverView: UIImageView {
    private(set) var album: Album?
    private var loading: Task<Void, Never>?
    private lazy var name = label(.round(14), grey, lines: 4)
    /// How dark it is, for the ones behind in a stack.
    var shade: CGFloat = 0 { didSet { dark.opacity = Float(shade) } }
    private let dark = CALayer()
    /// The holding colour. As the view's own background, Apple's zoom would stretch it down the whole page.
    private let base = CALayer()

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        layer.cornerRadius = coverCorner
        layer.cornerCurve = .continuous
        layer.minificationFilter = .trilinear
        dark.backgroundColor = UIColor.black.cgColor
        dark.opacity = 0
        layer.addSublayer(base)
        layer.addSublayer(dark)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ a: Album?, sharp: Bool = false) {
        let same = album?.id == a?.id
        if same, image != nil, !sharp { return }
        album = a
        loading?.cancel()
        guard let a else { image = nil; hold(UIColor(white: 0.13, alpha: 1)); return }
        let art = model.art, ready = (sharp ? art.ready(a, ArtStore.large) : nil) ?? art.ready(a, ArtStore.small)
        image = ready.map { UIImage(cgImage: $0) }
        hold(ready == nil ? UIColor(model.colours(a).key) : nil)
        name.isHidden = a.thumb != nil
        if a.thumb == nil {
            name.text = a.title
            name.textAlignment = .center
            if name.superview == nil { addSubview(name) }
        }
        guard a.thumb != nil else { return }
        loading = Task { [weak self] in
            if ready == nil, let i = await art.load(a, ArtStore.small), !Task.isCancelled, let self {
                arrive(i)
            }
            guard sharp, !Task.isCancelled, art.ready(a, ArtStore.large) == nil || ready == nil else { return }
            // The sharp copy arrives after the cover has finished growing, so decoding never shares its frames.
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled, let i = await art.load(a, ArtStore.large), !Task.isCancelled { self?.image = UIImage(cgImage: i) }
        }
    }

    /// An artist's photo instead.
    func show(photo p: String) {
        loading?.cancel()
        (album, name.isHidden) = (nil, true)
        let ready = model.art.ready(photo: p)
        image = ready.map { UIImage(cgImage: $0) }
        hold(ready == nil ? UIColor(white: 0.17, alpha: 1) : nil)
        guard ready == nil else { return }
        loading = Task { [weak self] in
            guard let i = await model.art.load(photo: p), !Task.isCancelled, let self else { return }
            arrive(i)
        }
    }

    private func hold(_ c: UIColor?) {
        base.removeAllAnimations()
        quietly { if let c { base.backgroundColor = c.cgColor }; base.opacity = c == nil ? 0 : 1 }
    }
    /// The holding colour fades off the picture. Fading the whole view would leave out its round edge.
    private func arrive(_ i: CGImage) {
        image = UIImage(cgImage: i)
        hold(nil)
        base.fade(from: 1, to: 0, 0.18)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        name.frame = bounds.insetBy(dx: 8, dy: 8)
        quietly { base.frame = bounds; dark.frame = bounds }
    }
}

/// A gradient that can be a mask, and moves with UIKit's own animations.
final class Fade: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    var gradient: CAGradientLayer { layer as! CAGradientLayer }
    init(_ colours: [UIColor], _ stops: [CGFloat], across: Bool = false) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        gradient.colors = colours.map(\.cgColor)
        gradient.locations = stops.map { NSNumber(value: $0) }
        if across { gradient.startPoint = CGPoint(x: 0, y: 0.5); gradient.endPoint = CGPoint(x: 1, y: 0.5) }
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Three bars that move while a song plays.
final class Bars: UIView {
    private let bars = (0..<3).map { _ in CALayer() }
    var colour = UIColor.white { didSet { for b in bars { b.backgroundColor = colour.cgColor } } }
    var moving = false { didSet { if moving != oldValue { go() } } }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 17, height: 16))
        for (i, b) in bars.enumerated() {
            b.anchorPoint = CGPoint(x: 0.5, y: 1)
            b.bounds = CGRect(x: 0, y: 0, width: 4, height: 16)
            b.position = CGPoint(x: 2 + 6.5 * Double(i), y: 16)
            b.cornerRadius = 2
            b.transform = CATransform3DMakeScale(1, 0.3, 1)
            layer.addSublayer(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Leaving the screen removes the movement, so it starts again on return.
    override func didMoveToWindow() { super.didMoveToWindow(); go() }

    private func go() {
        for (i, b) in bars.enumerated() {
            b.removeAnimation(forKey: "move")
            guard moving, window != nil, !model.calm else { continue }
            let a = CAKeyframeAnimation(keyPath: "transform.scale.y")
            a.values = [0.25, 0.85, 0.45, 1]
            a.keyTimes = [0, 0.45, 0.7, 1]
            a.duration = [0.9, 0.62, 0.76][i]
            a.timeOffset = [0, 0.4, 0.7][i]
            a.autoreverses = true
            a.repeatCount = .infinity
            b.add(a, forKey: "move")
        }
    }
}

/// Counts frames that came late, for measuring on the phone.
final class Frames: NSObject {
    private static var running: Frames?
    private let what: String, end: CFTimeInterval
    private var link: CADisplayLink!, last = 0.0, count = 0, late = 0, worst = 0.0

    static func watch(_ what: String, for time: Double = 0.8) { running?.link.invalidate(); running = Frames(what, time) }

    private init(_ what: String, _ time: Double) {
        self.what = what
        end = CACurrentMediaTime() + time
        super.init()
        link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick() {
        let t = link.timestamp
        if last > 0 {
            let d = t - last
            count += 1
            worst = max(worst, d)
            if d > 1.5 * (link.targetTimestamp - t) { late += 1 }
        }
        last = t
        guard t > end else { return }
        link.invalidate()
        log.notice("\(self.what, privacy: .public): \(self.count) frames, \(self.late) late, longest \(Int(self.worst * 1000)) ms")
        Self.running = nil
    }
}
