import Accelerate
import UIKit

/// The page's title while you change tab. Letters both names share travel to their new places, and the rest blur out and in around them.
/// It sits above the pages, so it doesn't fade with them. At rest, the page's own words take over again.
final class TitleFlight {
    /// What a page says at its top, and where its words start.
    struct Shown { let text: String, count: Int?, at: CGPoint, countAt: CGPoint; var size = TitleFlight.big.pointSize }
    /// One letter as a picture, from sharp to very soft. `mid` is its middle, measured from where the words start.
    private struct Glyph { let c: Character, steps: [CGImage], mid: CGPoint, size: CGSize, points: CGFloat }
    private final class Letter {
        let c: Character, layer = CALayer()
        var steps: [CGImage], x = Motion(), y = Motion(), points: CGFloat
        init(_ g: Glyph) {
            c = g.c
            steps = g.steps
            points = g.points
            layer.contents = g.steps[0]
            layer.bounds.size = g.size
            layer.actions = ["contents": NSNull(), "position": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        }
    }

    let layer = CALayer()
    /// Hides or shows the page's own title.
    var hides: (Bool) -> Void = { _ in }
    private(set) var flying = false
    private var letters: [Letter] = [], number: Letter?, count: Int?, turn = 0
    private static var kept: [String: [Glyph]] = [:]
    private static var numbers: [Int: Glyph] = [:]

    /// Draws what changing tab will need, a little at a time after launch, so the first change is as quick as the rest.
    static func warm(_ all: [(String, Int?)]) {
        Task {
            for (text, n) in all {
                try? await Task.sleep(for: .milliseconds(40))
                _ = set(text)
                if let n { _ = digits(n, soft: true) }
            }
        }
    }

    func go(from old: Shown?, to new: Shown?) {
        guard old != nil || new != nil || flying else { return }
        turn += 1
        let mine = turn
        quietly {
            if !flying { rest(old) }
            flying = true
            hides(true)
            spell(new)
            tell(new)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62 * slow) { [weak self] in if let self, mine == turn { end() } }
    }

    /// The page's own title shows again. The letters stay a moment longer, so there's no gap between the two.
    func end() {
        guard flying else { return }
        flying = false
        turn += 1
        let mine = turn
        hides(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in if let self, mine == turn { quietly { self.clear() } } }
    }

    private func clear() {
        layer.sublayers = nil
        letters = []
        number = nil
        count = nil
    }

    private func rest(_ s: Shown?) {
        clear()
        guard let s else { return }
        letters = Self.set(s.text, s.size).map { add($0, s.at) }
        count = s.count
        if let n = s.count { number = add(Self.digits(n), s.countAt) }
    }

    private func add(_ g: Glyph, _ p: CGPoint) -> Letter {
        let l = Letter(g)
        l.x.from = p.x + g.mid.x
        l.y.from = p.y + g.mid.y
        (l.x.to, l.y.to) = (l.x.from, l.y.from)
        l.layer.position = CGPoint(x: l.x.to, y: l.y.to)
        layer.addSublayer(l.layer)
        return l
    }

    private func spell(_ s: Shown?) {
        let was = letters, glyphs = s.map { Self.set($0.text, $0.size) } ?? [], keep = Self.shared(was.map(\.c), glyphs.map(\.c))
        letters = glyphs.enumerated().map { j, g in
            if let i = keep[j] {
                let l = was[i]
                l.steps = g.steps
                l.layer.contents = g.steps[0]
                move(l, to: CGPoint(x: s!.at.x + g.mid.x, y: s!.at.y + g.mid.y), time: 0.36, bounce: 0.28)
                appear(l)
                // A long name is smaller, so its letters change size on the way.
                if l.points != g.points {
                    l.layer.bounds.size = g.size
                    l.layer.spring("transform.scale", l.points / g.points, 1, time: 0.36)
                    l.points = g.points
                }
                return l
            }
            let l = add(g, s!.at)
            enter(l, after: 0.01 + 0.014 * Double(j))
            return l
        }
        let stay = Set(keep.values)
        for (i, l) in was.enumerated() where !stay.contains(i) { leave(l, after: 0.007 * Double(i)) }
    }

    /// The number of records slides along with the end of the title, and counts to its new value on the way.
    private func tell(_ s: Shown?) {
        let old = count
        count = s?.count
        guard let s, let n = s.count else {
            if let number { leave(number, after: 0) }
            number = nil
            return
        }
        guard let l = number, let old else {
            number = add(Self.digits(n, soft: true), s.countAt)
            return enter(number!, after: 0.1)
        }
        let g = Self.digits(n, soft: true)
        l.steps = g.steps
        l.layer.contents = g.steps[0]
        move(l, to: CGPoint(x: s.countAt.x + g.mid.x, y: s.countAt.y + g.mid.y), time: 0.36, bounce: 0.28)
        appear(l)
        guard old != n else { return }
        let a = CAKeyframeAnimation(keyPath: "contents"), steps = 18
        a.values = (0...steps).map { k in Self.digits(old + Int((Double(n - old) * (1 - pow(1 - Double(k) / Double(steps), 3))).rounded())).steps[0] }
        a.calculationMode = .discrete
        a.duration = 0.32 * slow
        l.layer.add(a, forKey: "contents")
    }

    // MARK: Movement

    private func move(_ l: Letter, to p: CGPoint, time: Double, bounce: Double = 0, after: Double = 0) {
        let now = CACurrentMediaTime()
        func go(_ m: inout Motion, _ to: CGFloat, _ key: String) {
            let v = m.value(now), way = to - v.at
            m = Motion(from: v.at, to: to, speed: v.speed, start: now + after * slow, time: time, bounce: bounce)
            guard abs(way) > 0.01 else { return l.layer.removeAnimation(forKey: key) }
            l.layer.spring(key, v.at, to, time: time, velocity: v.speed / way, bounce: bounce, after: after)
        }
        go(&l.x, p.x, "position.x")
        go(&l.y, p.y, "position.y")
        l.layer.position = p
    }

    private func enter(_ l: Letter, after: Double) {
        let p = l.layer.position
        l.x.from += 9
        l.x.to = l.x.from
        move(l, to: p, time: 0.3, after: after)
        l.layer.spring("transform.scale", 0.7, 1, time: 0.3, after: after)
        l.layer.fade(from: 0, to: 1, 0.17, after: after)
        soften(l, l.steps.reversed(), 0.26, after: after)
    }

    /// One that was still arriving goes on from where it is.
    private func appear(_ l: Letter) {
        let o = l.layer.presentation()?.opacity ?? 1
        guard o < 0.99, l.layer.animation(forKey: "opacity") != nil else { return }
        l.layer.fade(from: o, to: 1, 0.1)
        l.layer.spring("transform.scale", l.layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1, 1, time: 0.3)
    }

    private func leave(_ l: Letter, after: Double) {
        let o = l.layer.animation(forKey: "opacity") == nil ? 1 : l.layer.presentation()?.opacity ?? 1
        let size = l.layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        move(l, to: CGPoint(x: l.x.value(CACurrentMediaTime()).at - 5, y: l.y.to), time: 0.24, after: after)
        l.layer.spring("transform.scale", size, 0.75, time: 0.24, after: after)
        l.layer.fade(from: o, to: 0, 0.16, after: after)
        if l.layer.animation(forKey: "contents") == nil { soften(l, l.steps, 0.16, after: after) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (0.18 + after) * slow) { l.layer.removeFromSuperlayer() }
    }

    private func soften(_ l: Letter, _ steps: [CGImage], _ time: Double, after: Double) {
        guard steps.count > 1 else { return }
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = steps
        a.duration = time * slow
        a.beginTime = CACurrentMediaTime() + after * slow
        a.fillMode = .both
        l.layer.add(a, forKey: "contents")
    }

    // MARK: Letters

    /// The longest run of letters both words have, in order, so none of them cross. From a place in the new word to one in the old.
    static func shared(_ a: [Character], _ b: [Character]) -> [Int: Int] {
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1), out: [Int: Int] = [:], i = 0, j = 0
        for i in a.indices.reversed() { for j in b.indices.reversed() { d[i][j] = a[i] == b[j] ? d[i + 1][j + 1] + 1 : max(d[i + 1][j], d[i][j + 1]) } }
        while i < a.count, j < b.count {
            if a[i] == b[j] { out[j] = i; i += 1; j += 1 } else if d[i + 1][j] >= d[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }

    /// The fonts the page's own title and number use.
    private(set) static var big = UIFont.round(34, .bold), small = UIFont.digits(20)
    /// The iPhone's text size changed, so every letter is drawn again.
    static func resize() { (big, small, kept, numbers) = (.round(34, .bold), .digits(20), [:], [:]) }
    private static let pad: CGFloat = 14, dots: CGFloat = 3

    /// Every letter of a title, where the font itself puts it.
    private static func set(_ word: String, _ size: CGFloat = big.pointSize) -> [Glyph] {
        let key = "\(size) \(word)", big = big.withSize(size)
        if let k = kept[key] { return k }
        let t = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: big, .foregroundColor: UIColor.white]))
        let chars = Array(word)
        let glyphs = chars.indices.map { i in
            let at = String(chars[..<i]).utf16.count, x = CTLineGetOffsetForStringIndex(t, at, nil), end = CTLineGetOffsetForStringIndex(t, at + String(chars[i]).utf16.count, nil)
            return picture(String(chars[i]), big, .white, x: x, wide: end - x, soft: true)
        }
        if kept.count > 12 { kept = [:] }
        kept[key] = glyphs
        return glyphs
    }

    private static func digits(_ n: Int, soft: Bool = false) -> Glyph {
        if let g = numbers[n], !soft || g.steps.count > 1 { return g }
        // As wide for every number, so counting doesn't move it.
        let g = picture(n.formatted(), small, grey, x: 0, wide: Type.tall(60, 20), soft: soft)
        if numbers.count > 80 { numbers = [:] }
        numbers[n] = g
        return g
    }

    /// Draws at the same fraction of a pixel as on the page, so nothing shifts when the page's own words take over.
    private static func picture(_ s: String, _ font: UIFont, _ colour: UIColor, x: CGFloat, wide: CGFloat, soft: Bool) -> Glyph {
        let t = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: colour]))
        let left = (x * dots).rounded(.down) / dots, drop = Type.tall(24, 34), size = CGSize(width: (wide + 1).rounded(.up) + pad * 2, height: Type.tall(64, 34))
        func draw(_ k: CGFloat) -> CGContext {
            let c = CGContext(data: nil, width: Int(size.width * k), height: Int(size.height * k), bitsPerComponent: 8, bytesPerRow: Int(size.width * k) * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.scaleBy(x: k, y: k)
            c.setShouldSmoothFonts(false)
            c.textPosition = CGPoint(x: pad + x - left, y: drop)
            CTLineDraw(t, c)
            return c
        }
        var steps = [draw(dots).makeImage()!]
        if soft {
            // The soft ones are drawn small, because blur hides the difference.
            let c = draw(1), w = c.width, h = c.height, row = w * 4
            var next = [UInt8](repeating: 0, count: h * row)
            for size: UInt32 in [5, 11, 19] {
                next.withUnsafeMutableBytes { p in
                    var a = vImage_Buffer(data: c.data!, height: UInt(h), width: UInt(w), rowBytes: row), b = vImage_Buffer(data: p.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: row)
                    vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend))
                    c.data!.copyMemory(from: p.baseAddress!, byteCount: h * row)
                }
                steps.append(c.makeImage()!)
            }
        }
        return Glyph(c: s.first!, steps: steps, mid: CGPoint(x: left - pad + size.width / 2, y: drop - size.height / 2), size: size, points: font.pointSize)
    }
}
