import CoreImage
import QuartzCore

/// The first library's albums, on a wall that turns away into the dark. Then it comes round to face you and becomes Home.
/// The covers lie in one plane, so only the plane is turned, and only they move on it.
final class Wall {
    struct Seat { let id: String, rect: CGRect, corner: CGFloat }
    private final class Cell {
        let rect: CGRect, far: Double, id: String, level: Int, box = CALayer(), sharp = CALayer(), soft = CALayer()
        var isShown = false
        init(_ r: CGRect, _ far: Double, _ id: String) {
            (rect, self.far, self.id) = (r, far, id)
            level = far < 0.35 ? 0 : far < 0.65 ? 1 : 2
        }
        var light: Float { Float(1 + (0.14 - 1) * far) }
    }

    let layer = CALayer()
    private let room = CALayer(), plane = CALayer(), sheet = CALayer(), edge = CAGradientLayer(), black = CALayer()
    private let size: CGSize, side: CGFloat, step: CGFloat, began = CACurrentMediaTime()
    private var cells: [Cell] = []
    /// How long it takes to come round.
    static let turn = 1.35
    private static let lens: CGFloat = 2600, drift = 18.0
    private static let blurs: [Double] = [0, 1.4, 3.2]

    /// `seats` is where Home is about to show the albums that have a place there. `line` is any cover the wall's grid can line up with.
    init(_ size: CGSize, side: CGFloat, step: CGFloat, line: CGPoint, seats: [(id: String, rect: CGRect)], rest: [String]) {
        (self.size, self.side, self.step) = (size, side, step)
        let all = CGRect(origin: .zero, size: size), wide = size.width > size.height
        black.backgroundColor = CGColor(gray: 0, alpha: 1)
        edge.type = .radial
        edge.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)]
        edge.locations = [0.35, 1]
        edge.startPoint = CGPoint(x: 0.5, y: 0.5)
        edge.endPoint = CGPoint(x: 1.22, y: 1.22)
        for l in [layer, black, room, plane, sheet, edge] { l.frame = all }
        var lens = CATransform3DIdentity
        lens.m34 = -1 / Self.lens
        room.sublayerTransform = lens
        plane.transform = Self.turned(wide)
        for l in [black, room, edge] { layer.addSublayer(l) }
        room.addSublayer(plane)
        plane.addSublayer(sheet)
        lay(line, seats, rest, wide)
    }

    private static func turned(_ wide: Bool) -> CATransform3D {
        var t = CATransform3DMakeTranslation(0, 0, wide ? 420 : 380)
        t = CATransform3DRotate(t, 3 * .pi / 180, 1, 0, 0)
        t = CATransform3DRotate(t, (wide ? 17 : 15) * .pi / 180, 0, 1, 0)
        return CATransform3DTranslate(t, wide ? 120 : 50, wide ? -10 : 0, 0)
    }

    private func lay(_ line: CGPoint, _ seats: [(id: String, rect: CGRect)], _ rest: [String], _ wide: Bool) {
        let t = Self.turned(wide), left = Int(ceil(line.x / step)) + 4, up = Int(ceil(line.y / step)) + 3, reach = wide ? size.width * 1.17 : size.width * 2
        var free: [CGRect] = []
        for r in 0..<up * 2 + Int(size.height / step) {
            for c in 0..<left + Int(size.width / step) + 9 {
                let q = CGRect(x: line.x + CGFloat(c - left) * step, y: line.y + CGFloat(r - up) * step, width: side, height: side), x = q.midX - size.width / 2, y = q.midY - size.height / 2
                let z = 1 - (x * t.m13 + y * t.m23 + t.m43) / Self.lens, at = CGPoint(x: (x * t.m11 + y * t.m21 + t.m41) / z, y: (x * t.m12 + y * t.m22 + t.m42) / z)
                if z > 0.1, abs(at.x) < size.width / 2 + side * 0.9, abs(at.y) < size.height / 2 + side * 0.9 { free.append(q) }
            }
        }
        func put(_ i: Int, _ id: String) {
            let r = free.remove(at: i)
            cells.append(Cell(r, min(1, max(0, r.midX / reach)), id))
        }
        for s in seats {
            guard let i = Self.nearest(s.rect, free), Self.apart(free[i], s.rect) < step * 1.6 else { continue }
            put(i, s.id)
        }
        // Each spare place gets the album whose nearest copy is farthest away. A library too small for that leaves it black.
        let middle = CGRect(x: size.width * 0.4, y: size.height * 0.45, width: 0, height: 0)
        var used: [String: [CGRect]] = Dictionary(grouping: cells, by: \.id).mapValues { $0.map(\.rect) }, all: [String] = []
        for id in seats.map(\.id) + rest where !all.contains(id) { all.append(id) }
        while let i = Self.nearest(middle, free) {
            let q = free[i], best = all.map { id in (id, used[id]?.map { Self.apart($0, q) }.min() ?? .infinity) }.reduce(nil as (String, CGFloat)?) { a, b in a == nil || b.1 > a!.1 ? b : a }
            guard let best, best.1 > step * 3.8 else { free.remove(at: i); continue }
            used[best.0, default: []].append(q)
            put(i, best.0)
        }
        for c in cells {
            c.box.bounds.size = c.rect.size
            c.box.position = CGPoint(x: c.rect.midX, y: c.rect.midY)
            c.box.opacity = 0
            c.box.allowsGroupOpacity = false
            c.sharp.frame = c.box.bounds
            c.sharp.cornerRadius = 14
            c.sharp.cornerCurve = .continuous
            c.sharp.masksToBounds = true
            c.sharp.minificationFilter = .trilinear
            c.soft.frame = c.box.bounds.insetBy(dx: -side * Self.margin, dy: -side * Self.margin)
            sheet.addSublayer(c.box)
        }
    }

    private static func apart(_ a: CGRect, _ b: CGRect) -> CGFloat { hypot(a.midX - b.midX, a.midY - b.midY) }
    private static func nearest(_ r: CGRect, _ l: [CGRect]) -> Int? { l.indices.min { apart(l[$0], r) < apart(l[$1], r) } }

    /// The albums on it, the nearest first.
    var albums: [String] {
        var l: [String] = []
        for c in cells.sorted(by: { $0.far < $1.far }) where !l.contains(c.id) { l.append(c.id) }
        return l
    }
    var covers: Int { cells.count { $0.isShown } }
    private(set) var latest = CACurrentMediaTime()

    /// Its cover comes up out of the dark, wherever it is.
    func show(_ id: String, _ image: CGImage) async {
        let mine = cells.filter { $0.id == id && !$0.isShown }, side = Double(side)
        var soft: [Int: CGImage] = [:]
        for l in Set(mine.map(\.level)) where l > 0 { soft[l] = await Self.blur(image, Self.blurs[l] / side) }
        guard !Task.isCancelled else { return }
        quietly {
            for c in mine {
                c.isShown = true
                // Core Animation can't blur a layer on iPhone, and it would cost too much anyway, so far covers come blurred already.
                if let s = soft[c.level] { c.soft.contents = s; c.box.addSublayer(c.soft); c.sharp.opacity = 0 }
                c.sharp.contents = image
                c.box.addSublayer(c.sharp)
                c.box.fade(from: 0, to: c.light, 0.5, after: max(0, (began - CACurrentMediaTime()) / slow + 0.05 + c.far * 0.5))
            }
        }
        latest = CACurrentMediaTime()
    }

    private nonisolated static let margin = 0.1
    /// A cover with its round corners, blurred past its edges. `by` is a share of its side.
    @concurrent private nonisolated static func blur(_ i: CGImage, _ by: Double) async -> CGImage? {
        let s = 160.0, m = s * margin, all = CGRect(x: 0, y: 0, width: s + 2 * m, height: s + 2 * m), at = all.insetBy(dx: m, dy: m)
        guard let c = CGContext(data: nil, width: Int(all.width), height: Int(all.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.addPath(CGPath(roundedRect: at, cornerWidth: s * 0.095, cornerHeight: s * 0.095, transform: nil))
        c.clip()
        c.interpolationQuality = .high
        c.draw(i, in: at)
        guard let d = c.makeImage() else { return nil }
        return paint.createCGImage(CIImage(cgImage: d).applyingGaussianBlur(sigma: by * s), from: all)
    }
    private nonisolated static let paint = CIContext()

    /// It's always moving a little while it waits.
    private func wander(_ t: CFTimeInterval) -> Double { 40 * sin((t - began) / slow * Self.drift / 40) }
    func start() {
        let a = CAKeyframeAnimation(keyPath: "position.x"), time = 2 * .pi * 40 / Self.drift
        a.values = (0...60).map { size.width / 2 + 40 * sin(Double($0) / 60 * 2 * .pi) }
        a.duration = time * slow
        a.repeatCount = .infinity
        a.beginTime = began
        a.calculationMode = .cubic
        sheet.add(a, forKey: "wander")
    }

    /// Comes round to face you, with every cover that Home has a place for on its way there. Gives back the seats that have one coming.
    /// `card` is the picture behind Home's first album, which nothing should be in front of.
    func land(_ seats: [Seat], card: CGRect?) -> Set<Int> {
        let now = CACurrentMediaTime(), base = now, n = 48
        func keys(_ l: CALayer, _ key: String, _ f: (Double) -> Any) {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = (0...n).map { f(Self.along(Double($0) / Double(n))) }
            a.duration = Self.turn * slow
            a.beginTime = base
            a.fillMode = .both
            a.isRemovedOnCompletion = false
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(a, forKey: key)
        }
        func step(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }
        func mix(_ a: CGFloat, _ b: CGFloat, _ k: Double) -> CGFloat { a + (b - a) * k }
        func move(_ l: CALayer, _ key: String, _ to: Any) {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = l.value(forKeyPath: key)
            a.toValue = to
            a.duration = Self.turn * slow
            a.beginTime = base
            a.fillMode = .both
            a.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.12, 1)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(a, forKey: key)
            l.setValue(to, forKeyPath: key)
        }

        var left = cells.filter(\.isShown), taken: [(cell: Cell, seat: Seat)] = [], met = Set<Int>()
        for (i, s) in seats.enumerated() {
            guard let k = left.indices.filter({ left[$0].id == s.id }).min(by: { Self.apart(left[$0].rect, s.rect) < Self.apart(left[$1].rect, s.rect) }), Self.apart(left[k].rect, s.rect) < self.step * 1.8 else { continue }
            taken.append((left.remove(at: k), s))
            met.insert(i)
        }
        quietly {
            sheet.removeAnimation(forKey: "wander")
            var along = 0.0
            let from = wander(now), speed = cos((now - began) / slow * Self.drift / 40) * Self.drift
            let a = CAKeyframeAnimation(keyPath: "position.x")
            a.values = (0...n).map { i in along = Double(i) / Double(n); return size.width / 2 + (from + speed * along * Self.turn) * (1 - Self.along(along)) }
            a.duration = Self.turn * slow
            a.beginTime = base
            a.fillMode = .both
            sheet.add(a, forKey: "wander")
            move(plane, "transform", CATransform3DIdentity)
            keys(edge, "opacity") { 1 - step($0 / 0.8) }
            keys(black, "opacity") { 1 - step(($0 - 0.86) / 0.14) }
            for (c, s) in taken {
                c.box.removeFromSuperlayer()
                sheet.addSublayer(c.box)
                let k = s.rect.width / side, was = Double((c.box.presentation() ?? c.box).opacity)
                move(c.box, "position", CGPoint(x: s.rect.midX, y: s.rect.midY))
                move(c.box, "transform.scale", k)
                move(c.sharp, "cornerRadius", s.corner / k)
                keys(c.box, "opacity") { was + (1 - was) * step(($0 - 0.2) / 0.8) }
                if c.sharp.opacity == 0 {
                    keys(c.sharp, "opacity") { step($0 / 0.45) }
                    keys(c.soft, "opacity") { 1 - step(($0 - 0.3) / 0.4) }
                }
            }
            for c in left {
                // A row that's going lower or higher takes its spare covers with it.
                let near = taken.min { abs($0.cell.rect.midY - c.rect.midY) < abs($1.cell.rect.midY - c.rect.midY) }, y = c.rect.midY + (near.map { $0.seat.rect.midY - $0.cell.rect.midY } ?? 0)
                let soon = card.map { $0.intersects(c.rect.offsetBy(dx: 0, dy: y - c.rect.midY)) } ?? false, was = Double((c.box.presentation() ?? c.box).opacity)
                move(c.box, "position", CGPoint(x: c.rect.midX, y: y))
                keys(c.box, "opacity") { was * (1 - (soon ? step(($0 - 0.06) / 0.3) : step(($0 - 0.35) / 0.4))) }
            }
        }
        return met
    }

    /// How far round it is, a share of the way through.
    private static func along(_ x: Double) -> Double {
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<20 {
            t = (low + high) / 2
            if 3 * (1 - t) * (1 - t) * t * 0.45 + 3 * (1 - t) * t * t * 0.12 + t * t * t < x { low = t } else { high = t }
        }
        return 3 * (1 - t) * t * t + t * t * t
    }
}
