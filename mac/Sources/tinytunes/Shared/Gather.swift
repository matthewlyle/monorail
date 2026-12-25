import CoreText
import SwiftUI

/// A playlist being made: its covers fly in and square up into its picture, its name comes up, and it leaves for where it lives.
final class Gather {
    enum Feel { case land, name }
    let layer = CALayer()
    private let dark = CALayer(), wash = CALayer(), done = CALayer(), picture = CALayer(), words = CALayer(), count = CATextLayer()
    private var flying: [CALayer] = [], tasks: [Task<Void, Never>] = [], gone = false
    private let leave: () -> (rect: CGRect, corner: CGFloat)?, finish: () -> Void

    struct Piece { let album: Album, image: CGImage? }

    /// `top` makes up the picture, one cover or four, and `rest` lands under it. `from` is where the picture is now, if it's on screen.
    init(on host: CALayer, _ size: CGSize, top: [Piece], rest: [Piece], title: String, songs: Int, colours: Colours, from: CGRect?, scale: CGFloat, feel: @escaping (Feel) -> Void = { _ in }, leave: @escaping () -> (rect: CGRect, corner: CGFloat)?, finish: @escaping () -> Void) {
        self.leave = leave
        self.finish = finish
        let phone = size.width < 600, side = (phone ? min(250, size.width - 100) : min(300, size.height * 0.42)).rounded(), box = CGRect(x: ((size.width - side) / 2).rounded(), y: ((size.height - side) * (phone ? 0.35 : 0.34)).rounded(), width: side, height: side)
        quietly {
            layer.frame = CGRect(origin: .zero, size: size)
            layer.masksToBounds = true
            layer.zPosition = 1000
            // First, because movement given to a layer that isn't on screen yet is lost.
            host.addSublayer(layer)
            for l in [dark, wash] { l.frame = layer.bounds; layer.addSublayer(l) }
            dark.backgroundColor = CGColor(gray: 0, alpha: 0.88)
            // Black, like the page it leaves and the one it lands on.
            wash.backgroundColor = CGColor(gray: 0, alpha: 1)
            dark.fade(from: 0, to: 1, 0.2)
            wash.fade(from: 0, to: 1, 0.6, after: 0.42)

            let step = 0.052, one = top.count == 1
            var last = 0.0, lands: [Double] = []
            func part(_ i: Int, in r: CGRect) -> CGRect { one ? r : CGRect(x: r.minX + CGFloat(i % 2) * r.width / 2, y: r.minY + CGFloat(i / 2) * r.height / 2, width: r.width / 2, height: r.height / 2) }
            for (i, p) in (rest + top).enumerated() {
                let n = i - rest.count, under = n < 0, to = under ? box : part(n, in: box), l = card(p, to, music: colours)
                if !under, !one { l.cornerRadius = coverRound; l.maskedCorners = [[.layerMinXMinYCorner], [.layerMaxXMinYCorner], [.layerMinXMaxYCorner], [.layerMaxXMaxYCorner]][n] }
                layer.addSublayer(l)
                flying.append(l)
                let wait = under ? Double(i) * step : Double(rest.count) * step * 0.75 + Double(n) * 0.07, angle = Double(i) * 2.4 + 0.6
                last = max(last, wait)
                if let from, !under {
                    let f = part(n, in: from)
                    l.spring("position", CGPoint(x: f.midX, y: f.midY), l.position, time: 0.46, bounce: 0.3, after: wait)
                    l.spring("transform.scale", f.width / to.width, 1, time: 0.46, bounce: 0.3, after: wait)
                } else {
                    let far: CGFloat = phone ? 330 : 430, at = CGPoint(x: l.position.x + cos(angle) * far, y: l.position.y + sin(angle) * far * 0.8), turn = (i % 2 == 0 ? -1 : 1) * Double(14 + i * 3) * .pi / 180
                    l.fade(from: 0, to: 1, 0.09, after: wait)
                    if under {
                        let out: (Float, Float, Float, Float) = (0.2, 0.9, 0.2, 1)
                        l.glide("position", to: l.position, 0.62, after: wait, from: at, out)
                        l.glide("transform.scale", to: 1, 0.62, after: wait, from: 0.34, out)
                        l.glide("transform.rotation.z", to: 0, 0.62, after: wait, from: turn, out)
                    } else {
                        l.spring("position", at, l.position, time: 0.46, bounce: 0.36, after: wait)
                        l.spring("transform.scale", 0.34, 1, time: 0.46, bounce: 0.36, after: wait)
                        l.spring("transform.rotation.z", turn, 0, time: 0.46, bounce: 0.36, after: wait)
                    }
                }
                if !under { lands.append(wait + 0.24) }
            }
            let there = last + 0.43

            done.frame = box
            done.shadowPath = CGPath(roundedRect: done.bounds, cornerWidth: coverRound, cornerHeight: coverRound, transform: nil)
            done.shadowOpacity = 0.4
            done.shadowRadius = 30
            done.shadowOffset = CGSize(width: 0, height: 20)
            picture.frame = done.bounds
            picture.cornerRadius = coverRound
            picture.masksToBounds = true
            for (i, p) in top.enumerated() { picture.addSublayer(card(p, part(i, in: done.bounds), music: colours, bare: true)) }
            done.addSublayer(picture)
            done.fade(from: 0, to: 1, 0.001, after: there + 0.33)
            layer.addSublayer(done)

            layer.addSublayer(words)
            spell(title, y: box.maxY + (phone ? 24 : 28), width: size.width, big: phone ? 34 : 44, ink: .white, scale: scale, after: there)
            count.contentsScale = scale
            count.alignmentMode = .center
            count.font = Device.font(20)
            count.fontSize = 20
            count.foregroundColor = CGColor(gray: 0.67, alpha: 1)
            count.actions = ["contents": NSNull(), "string": NSNull()]
            count.frame = CGRect(x: 0, y: box.maxY + (phone ? 72 : 86), width: size.width, height: 26)
            count.string = Say.songs(1)
            count.fade(from: 0, to: 1, 0.26, after: there + 0.26)
            layer.addSublayer(count)

            for t in lands { later(t) { feel(.land) } }
            later(there) { feel(.name) }
            tasks.append(Task { [weak self] in
                let start = ContinuousClock.now, all = there + 0.75
                while !Task.isCancelled {
                    let t = min(1, start.duration(to: .now) / .seconds(all * slow)), n = max(1, Int((Double(songs) * t).rounded()))
                    self?.count.string = Say.songs(n)
                    if t == 1 { return }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            })
            later(there + 1.6) { [weak self] in self?.go() }
        }
        CATransaction.flush()
    }

    private let coverRound: CGFloat = 6

    private func later(_ s: Double, _ f: @escaping () -> Void) {
        tasks.append(Task {
            try? await Task.sleep(for: .seconds(s * slow))
            if !Task.isCancelled { f() }
        })
    }

    private static func solid(_ c: Color) -> CGColor {
        let (r, g, b) = Device.parts(c)
        return CGColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    private func card(_ p: Piece, _ r: CGRect, music c: Colours, bare: Bool = false) -> CALayer {
        let l = CALayer()
        l.frame = r
        l.contents = p.image
        l.contentsGravity = .resizeAspectFill
        l.minificationFilter = .trilinear
        l.backgroundColor = p.image == nil ? Self.solid(c.key) : nil
        l.masksToBounds = true
        if !bare { l.cornerRadius = coverRound }
        return l
    }

    /// Each letter arrives by itself. Scripts whose letters join come up as a whole.
    private func spell(_ title: String, y: CGFloat, width: CGFloat, big: CGFloat, ink: Color, scale: CGFloat, after: Double) {
        func line(_ s: String, _ size: CGFloat) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: Device.font(size, .bold)])) }
        func wide(_ l: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) }
        let room = width - 48, all = wide(line(title, big)), size = max(20, min(big, big * room / max(1, all))), l = line(title, size), x = (width - min(room, wide(l))) / 2, high = size * 1.3
        let apart = wide(l) <= room + 1 && title.unicodeScalars.allSatisfy { $0.value < 0x590 }
        var at = 0
        for (i, c) in (apart ? title.map(String.init) : [title]).enumerated() {
            let from = CTLineGetOffsetForStringIndex(l, at, nil), t = CATextLayer()
            at += c.utf16.count
            let to = apart ? CTLineGetOffsetForStringIndex(l, at, nil) : room
            guard c != " " else { continue }
            t.contentsScale = scale
            t.font = Device.font(size, .bold)
            t.fontSize = size
            t.foregroundColor = Self.solid(ink)
            t.string = c
            t.truncationMode = apart ? .none : .end
            // Wider than the letter, or the edge of a round one is cut off.
            t.alignmentMode = .center
            t.frame = CGRect(x: x + from - 6, y: y, width: to - from + 12, height: high)
            words.addSublayer(t)
            let wait = after + min(Double(i) * 0.026, 0.36)
            t.fade(from: 0, to: 1, 0.12, after: wait)
            t.spring("transform.translation.y", size * 0.5, 0, time: 0.4, bounce: 0.4, after: wait)
            t.spring("transform.scale", 0.8, 1, time: 0.4, bounce: 0.4, after: wait)
        }
    }

    /// It has been seen, or you clicked to get on with it.
    func go() {
        guard !gone else { return }
        gone = true
        tasks.forEach { $0.cancel() }
        let to = leave()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [self] in
            finish()
            quietly { layer.removeFromSuperlayer() }
        }
        flying.forEach { $0.removeFromSuperlayer() }
        done.removeAllAnimations()
        done.opacity = 1
        for l in [words, count] { l.fade(from: l.presentation()?.opacity ?? 1, to: 0, 0.14) }
        for l in [dark, wash] { l.fade(from: l.presentation()?.opacity ?? 1, to: 0, 0.36) }
        if let (r, corner) = to {
            let k = r.width / done.bounds.width
            done.spring("position", done.position, CGPoint(x: r.midX, y: r.midY), time: 0.46, bounce: 0.14)
            done.spring("transform.scale", 1, k, time: 0.46, bounce: 0.14)
            done.glide("shadowOpacity", to: 0, 0.4)
            picture.spring("cornerRadius", picture.cornerRadius, corner / k, time: 0.4)
        } else { done.fade(from: 1, to: 0, 0.25) }
        CATransaction.commit()
        CATransaction.flush()
    }
}

extension Music {
    /// The covers for a new playlist's moment. Slow ones are left as their colour, because it can't wait for them.
    func pieces(_ l: [Track]) async -> (top: [Gather.Piece], rest: [Gather.Piece]) {
        var seen: Set<String> = []
        let all = l.map(\.album).filter { seen.insert($0).inserted }.prefix(12).compactMap { lists.byID[$0] }, top = all.count < 4 ? 1 : 4
        await covers(all)
        func piece(_ a: Album) -> Gather.Piece { .init(album: a, image: art.ready(a, ArtStore.large) ?? art.ready(a, ArtStore.small)) }
        return (all.prefix(top).map(piece), all.dropFirst(top).map(piece))
    }
}
