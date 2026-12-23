import Accelerate
import AppKit

/// The page's title while you change tab. Letters both names share travel to their new places, and the rest blur out and in around them.
/// It sits above the pages, so it doesn't fade with them. At rest, the page's own words take over again.
final class TitleFlight {
    /// What a page says at its top, and where.
    struct Shown: Equatable { var text: String, x: CGFloat, y: CGFloat, count: Int? }
    /// One letter as a picture, from sharp to very soft, and the middle of it.
    private struct Glyph { let c: Character, steps: [CGImage], mid: CGPoint, size: CGSize }
    private final class Letter {
        let c: Character, layer = CALayer()
        var x = Motion(), y = Motion()
        init(_ g: Glyph) {
            c = g.c
            layer.contents = g.steps[0]
            layer.contentsScale = 2
            layer.bounds.size = g.size
            layer.actions = ["contents": NSNull(), "position": NSNull(), "opacity": NSNull(), "transform": NSNull()]
        }
    }

    let layer = CALayer()
    private(set) var flying = false
    private let model: Model
    private var letters: [Letter] = [], number: Letter?, count: Int?, turn = 0
    private static var kept: [String: (glyphs: [Glyph], wide: CGFloat)] = [:]
    private static var numbers: [String: Glyph] = [:]

    init(model: Model) {
        self.model = model
        layer.zPosition = 60
    }

    /// Draws what changing tab will need, a little at a time after launch, so the first change is as quick as the rest.
    func warm(_ all: [Shown]) {
        Task {
            for s in all {
                try? await Task.sleep(for: .milliseconds(40))
                let wide = Self.set(s.text).wide
                guard let n = s.count else { continue }
                _ = Self.digits(n, after: wide, soft: true)
                for o in all {
                    guard let from = o.count, from != n else { continue }
                    try? await Task.sleep(for: .milliseconds(40))
                    _ = Self.counting(from, n, after: wide)
                }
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
            model.titleFlying = true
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
        model.titleFlying = false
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
        let word = Self.set(s.text)
        letters = word.glyphs.map { add($0, s) }
        count = s.count
        if let n = s.count { number = add(Self.digits(n, after: word.wide), s) }
    }

    private func add(_ g: Glyph, _ s: Shown) -> Letter {
        let l = Letter(g)
        l.x.from = s.x + g.mid.x
        l.y.from = s.y + g.mid.y
        (l.x.to, l.y.to) = (l.x.from, l.y.from)
        l.layer.position = CGPoint(x: l.x.to, y: l.y.to)
        layer.addSublayer(l.layer)
        return l
    }

    private func spell(_ s: Shown?) {
        let was = letters, glyphs = s.map { Self.set($0.text).glyphs } ?? [], keep = Self.shared(was.map(\.c), glyphs.map(\.c))
        letters = glyphs.enumerated().map { j, g in
            if let i = keep[j] {
                let l = was[i]
                l.layer.contents = g.steps[0]
                move(l, to: CGPoint(x: s!.x + g.mid.x, y: s!.y + g.mid.y), time: 0.36, bounce: 0.28)
                appear(l)
                return l
            }
            let l = add(g, s!)
            enter(l, g.steps, after: 0.01 + 0.014 * Double(j))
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
        let wide = Self.set(s.text).wide
        guard let l = number, let old else {
            let g = Self.digits(n, after: wide, soft: true)
            number = add(g, s)
            return enter(number!, g.steps, after: 0.1)
        }
        let g = Self.digits(n, after: wide)
        l.layer.contents = g.steps[0]
        move(l, to: CGPoint(x: s.x + g.mid.x, y: s.y + g.mid.y), time: 0.36, bounce: 0.28)
        appear(l)
        guard old != n else { return }
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = Self.counting(old, n, after: wide)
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

    private func enter(_ l: Letter, _ steps: [CGImage], after: Double) {
        let p = l.layer.position
        l.x.from += 10
        l.x.to = l.x.from
        move(l, to: p, time: 0.3, after: after)
        l.layer.spring("transform.scale", 0.7, 1, time: 0.3, after: after)
        l.layer.fade(from: 0, to: 1, 0.17, after: after)
        soften(l, steps.reversed(), 0.26, after: after)
    }

    /// One that was still arriving goes on from where it is.
    private func appear(_ l: Letter) {
        let o = l.layer.presentation()?.opacity ?? 1
        if o < 0.99, l.layer.animation(forKey: "opacity") != nil {
            l.layer.fade(from: o, to: 1, 0.1)
            l.layer.spring("transform.scale", l.layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1, 1, time: 0.3)
        }
    }

    private func leave(_ l: Letter, after: Double) {
        let o = l.layer.animation(forKey: "opacity") == nil ? 1 : l.layer.presentation()?.opacity ?? 1
        let size = l.layer.presentation()?.value(forKeyPath: "transform.scale") ?? 1
        move(l, to: CGPoint(x: l.x.value(CACurrentMediaTime()).at - 6, y: l.y.to), time: 0.24, after: after)
        l.layer.spring("transform.scale", size, 0.75, time: 0.24, after: after)
        l.layer.fade(from: o, to: 0, 0.16, after: after)
        if l.layer.animation(forKey: "contents") == nil, let g = Self.kept.values.lazy.flatMap(\.glyphs).first(where: { $0.steps[0] === l.layer.contents as AnyObject }) { soften(l, g.steps, 0.16, after: after) }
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

    private static var widths: [String: CGFloat] = [:]
    static func width(_ word: String) -> CGFloat {
        if let w = widths[word] { return w }
        let w = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: big, .tracking: tracking, .ligature: 0])), nil, nil, nil)
        widths[word] = w
        return w
    }

    /// The longest run of letters both words have, in order, so none of them cross. From a place in the new word to one in the old.
    static func shared(_ a: [Character], _ b: [Character]) -> [Int: Int] {
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1), out: [Int: Int] = [:], i = 0, j = 0
        for i in a.indices.reversed() { for j in b.indices.reversed() { d[i][j] = a[i] == b[j] ? d[i + 1][j + 1] + 1 : max(d[i + 1][j], d[i][j + 1]) } }
        while i < a.count, j < b.count {
            if a[i] == b[j] { out[j] = i; i += 1; j += 1 } else if d[i + 1][j] >= d[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }

    /// The first line of words sits here on every page, and the number shares it.
    private static let line: CGFloat = 107.5, pad: CGFloat = 14
    static let size: CGFloat = 40.5, tracking: CGFloat = -0.55
    private static let big = rounded(size, .bold)
    private static let small: NSFont = {
        let f = rounded(20)
        return NSFont(descriptor: f.fontDescriptor.addingAttributes([.featureSettings: [[NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType, .selectorIdentifier: kMonospacedNumbersSelector]]]), size: 20) ?? f
    }()

    /// Every letter of a title, where the font itself puts it.
    private static func set(_ word: String) -> (glyphs: [Glyph], wide: CGFloat) {
        if let k = kept[word] { return k }
        let t = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: big, .tracking: tracking, .ligature: 0, .foregroundColor: NSColor.white]))
        let chars = Array(word), wide = CTLineGetTypographicBounds(t, nil, nil, nil)
        let glyphs = chars.indices.map { i in
            let at = String(chars[..<i]).utf16.count, x = CTLineGetOffsetForStringIndex(t, at, nil), end = CTLineGetOffsetForStringIndex(t, at + String(chars[i]).utf16.count, nil)
            let one = CTLineCreateWithAttributedString(NSAttributedString(string: String(chars[i]), attributes: [.font: big, .foregroundColor: NSColor.white]))
            return picture(one, chars[i], x: x, wide: end - x, soft: true)
        }
        kept[word] = (glyphs, wide)
        return (glyphs, wide)
    }

    /// Draws a title's letters before they're needed.
    static func ready(_ word: String) { _ = set(word) }

    private static func counting(_ a: Int, _ b: Int, after wide: CGFloat) -> [CGImage] {
        let steps = 18
        return (0...steps).map { k in let t = 1 - pow(1 - Double(k) / Double(steps), 3); return digits(a + Int((Double(b - a) * t).rounded()), after: wide).steps[0] }
    }

    private static func digits(_ n: Int, after wide: CGFloat, soft: Bool = false) -> Glyph {
        let key = "\(n) \(wide)"
        if let g = numbers[key], !soft || g.steps.count > 1 { return g }
        let grey = NSColor(white: 0.67, alpha: 1), t = CTLineCreateWithAttributedString(NSAttributedString(string: n.formatted(), attributes: [.font: small, .foregroundColor: grey]))
        // As wide for every number, so counting doesn't move it.
        let g = picture(t, "#", x: wide + 14, wide: 76, tall: 52, drop: 20, soft: soft)
        if numbers.count > 500 { numbers = [:] }
        numbers[key] = g
        return g
    }

    /// Draws at the same fraction of a pixel as on the page, so nothing shifts when the page's own words take over.
    private static func picture(_ t: CTLine, _ c: Character, x: CGFloat, wide: CGFloat, tall: CGFloat = 80, drop: CGFloat = 28, soft: Bool) -> Glyph {
        let left = (x * 2).rounded(.down) / 2, w = Int((wide + 1).rounded(.up) + pad * 2) * 2, h = Int(tall) * 2, row = w * 4
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.scaleBy(x: 2, y: 2)
        ctx.setShouldSmoothFonts(false)
        ctx.textPosition = CGPoint(x: pad + x - left, y: drop)
        CTLineDraw(t, ctx)
        var steps = [ctx.makeImage()!]
        if soft {
            var next = [UInt8](repeating: 0, count: h * row)
            for size: UInt32 in [9, 21, 37] {
                next.withUnsafeMutableBytes { p in
                    var a = vImage_Buffer(data: ctx.data!, height: UInt(h), width: UInt(w), rowBytes: row), b = vImage_Buffer(data: p.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: row)
                    vImageTentConvolve_ARGB8888(&a, &b, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend))
                    ctx.data!.copyMemory(from: p.baseAddress!, byteCount: h * row)
                }
                steps.append(ctx.makeImage()!)
            }
        }
        let size = CGSize(width: CGFloat(w) / 2, height: tall)
        return Glyph(c: c, steps: steps, mid: CGPoint(x: left - pad + size.width / 2, y: line + drop - tall / 2), size: size)
    }
}
