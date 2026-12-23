import QuartzCore

/// The icon's little speaker, for the welcome. It moves to a slow beat, thumps when asked, and can be switched off.
final class Speaker {
    let layer = CALayer()
    private let lit = CALayer(), unlit = CALayer()
    private var cones: [Cone] = []

    private struct Cone { let ring: CALayer, cone: CAGradientLayer, cap: CAGradientLayer, at: CGPoint, radius: CGFloat, large: Bool, lit: Bool }

    /// Its shape, in the icon's own numbers.
    private static let frame = CGRect(x: 150, y: 90, width: 724, height: 844)
    static let shape = frame.width / frame.height

    init() {
        for (box, on) in [(lit, true), (unlit, false)] {
            for (y, r) in [(222.0, 112.0), (634.0, 278.0)] {
                let ring = CALayer()
                ring.backgroundColor = Self.rgb(on ? 0x120616 : 0x000000)
                ring.borderColor = Self.rgb(0x2c2c31)
                let cone = Self.gradient(on ? [0x120616, 0x2b1430, 0x5a3558] : [0x0c0c0e, 0x17171a, 0x2c2c31], [0, 0.45, 1])
                let cap = Self.gradient(on ? [0xfff1ea, 0xff8f7a] : [0x4a4a50, 0x2a2a2e], [0, 1], from: CGPoint(x: 0.38, y: 0.32), reach: 0.8)
                for l in [ring, cone, cap] { box.addSublayer(l) }
                cones.append(Cone(ring: ring, cone: cone, cap: cap, at: CGPoint(x: 512, y: y), radius: r, large: r > 200, lit: on))
            }
            layer.addSublayer(box)
        }
        unlit.opacity = 0
    }

    /// The icon's background.
    static func dusk() -> CAGradientLayer {
        let g = CAGradientLayer()
        g.colors = [0x3a1145, 0xa02a5e, 0xf0705f].map(rgb)
        g.locations = [0, 0.52, 1]
        g.startPoint = CGPoint(x: 0.2, y: 0)
        g.endPoint = CGPoint(x: 0.8, y: 1)
        return g
    }

    /// Where covers rest around it, as a share of the window, in the order they come out.
    static func spots(wide: Bool) -> [CGPoint] {
        (wide ? [(0.12, 0.26), (0.88, 0.26), (0.1, 0.5), (0.9, 0.5), (0.24, 0.38), (0.76, 0.37), (0.17, 0.76), (0.83, 0.77), (0.27, 0.13), (0.72, 0.12), (0.04, 0.86), (0.96, 0.87)]
            : [(0.13, 0.13), (0.88, 0.12), (0.07, 0.36), (0.94, 0.38), (0.1, 0.61), (0.91, 0.62), (0.5, 0.06), (0.17, 0.85), (0.83, 0.86), (0.5, 0.93), (0.31, 0.76), (0.7, 0.77)]).map { CGPoint(x: $0.0, y: $0.1) }
    }

    /// The middle of the large cone, where covers come out.
    var mouth: CGPoint { spot(cones[1].at) }

    private func spot(_ p: CGPoint) -> CGPoint {
        let k = layer.bounds.height / Self.frame.height
        return CGPoint(x: (p.x - Self.frame.minX) * k, y: (p.y - Self.frame.minY) * k)
    }

    func place(center: CGPoint, height: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(x: 0, y: 0, width: height * Self.shape, height: height)
        layer.position = center
        let k = height / Self.frame.height
        for l in [lit, unlit] { l.frame = layer.bounds }
        for c in cones {
            for (l, r) in [(c.ring, c.radius), (c.cone, c.radius * 0.86), (c.cap, c.radius * 0.4)] as [(CALayer, CGFloat)] {
                l.bounds = CGRect(x: 0, y: 0, width: r * 2 * k, height: r * 2 * k)
                l.cornerRadius = r * k
                l.position = spot(c.at)
            }
            c.ring.borderWidth = c.lit ? 0 : 4 * k
        }
        CATransaction.commit()
    }

    /// Off, it's grey and still.
    func turn(on: Bool, time: Double = 0.5) {
        for (l, o) in [(lit, on), (unlit, !on)] as [(CALayer, Bool)] {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = l.presentation()?.opacity ?? l.opacity
            a.toValue = o ? 1 : 0
            a.duration = time
            quietly { l.opacity = o ? 1 : 0 }
            l.add(a, forKey: "turn")
        }
    }

    private(set) var beating = false
    func beat(_ on: Bool) {
        guard on != beating else { return }
        beating = on
        let start = CACurrentMediaTime() + 0.35
        for c in cones where c.lit {
            let low: (CALayer, [Double], [Double]) = (c.cone, [1, 1.028, 0.994, 1, 1, 1.018, 1, 1], [0, 0.05, 0.16, 0.26, 0.5, 0.55, 0.68, 1])
            let cap: (CALayer, [Double], [Double]) = (c.cap, [1, 1.11, 0.98, 1, 1, 1.07, 1, 1], [0, 0.05, 0.18, 0.28, 0.5, 0.55, 0.7, 1])
            let high: [(CALayer, [Double], [Double])] = [c.cone, c.cap].map { ($0, [1, 1, 1.07, 1, 1, 1.07, 1, 1], [0, 0.24, 0.28, 0.38, 0.74, 0.78, 0.88, 1]) }
            for (l, v, t) in c.large ? [low, cap] : high {
                guard on else { l.removeAnimation(forKey: "beat"); continue }
                let a = Self.bounce(v, t, 2.2)
                a.repeatCount = .infinity
                a.beginTime = start
                a.isRemovedOnCompletion = false
                l.add(a, forKey: "beat")
            }
        }
    }

    func thump(_ k: Double = 1) {
        for c in cones where c.lit {
            for (l, far, time) in c.large ? [(c.cone, 0.035, 0.34), (c.cap, 0.15, 0.36)] : [(c.cone, 0.05, 0.3), (c.cap, 0.05, 0.3)] {
                let a = Self.bounce([0, far * k, -far * k / 4, 0], [0, 0.18, 0.55, 1], time)
                // On top of the beat, not instead of it.
                a.isAdditive = true
                l.add(a, forKey: "thump")
            }
        }
    }

    private static func bounce(_ v: [Double], _ t: [Double], _ time: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "transform.scale")
        a.values = v
        a.keyTimes = t.map { $0 as NSNumber }
        a.duration = time
        a.timingFunctions = t.dropFirst().map { _ in CAMediaTimingFunction(name: .easeOut) }
        return a
    }

    private static func rgb(_ c: Int) -> CGColor { CGColor(srgbRed: CGFloat(c >> 16) / 255, green: CGFloat(c >> 8 & 255) / 255, blue: CGFloat(c & 255) / 255, alpha: 1) }

    private static func gradient(_ c: [Int], _ at: [NSNumber], from: CGPoint = CGPoint(x: 0.5, y: 0.5), reach: CGFloat = 0.5) -> CAGradientLayer {
        let g = CAGradientLayer()
        g.type = .radial
        g.colors = c.map(rgb)
        g.locations = at
        g.startPoint = from
        g.endPoint = CGPoint(x: from.x + reach, y: from.y + reach)
        g.masksToBounds = true
        return g
    }
}
