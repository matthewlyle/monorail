import UIKit

/// One black shape in Room. Closed, it's the round button in the corner. Open, it's a list of songs: the last few played, the one playing, what's next, then something similar or a radio. With none of those, it's a card at the bottom.
final class QueueView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private enum Part { case played, now, next, after }
    private struct Line { let song: Queued, part: Part, y, height: CGFloat, head: Bool }
    /// Songs in a row from one album share a cover, which stays in view while they scroll past.
    private struct Run { let id: Int, album: Album, part: Part, y: CGFloat; var end: CGFloat, songs: [Int] }
    /// Songs under your finger. `order` is the queue as it would be if you let go.
    private struct Lift { let ids: Set<Int>, songs: [Queued], rest: [Queued], mids: [CGFloat], whole: Bool, grab: CGFloat; var finger: CGFloat, order: [Queued], to: Int }
    private struct Swipe { let ids: Set<Int>, part: Part, views: [UIView], bins: [UIView], far: CGFloat; var armed = false }

    private static let side: CGFloat = 46
    private static var foot: CGFloat { 148 + Controls.time }
    private static var two: CGFloat { 15 + Row.one + Row.other }
    private static var plain: CGFloat { 20 + Row.one }
    private static var tail: CGFloat { Type.isLarge ? 14 + 2 * Type.tall(22, 17) : 36 + Type.tall(22, 17) }
    private static let edge: CGFloat = 4, gap: CGFloat = 8

    /// Where Room's cover is, when it's the song that's playing.
    var spot: () -> CGRect? = { nil }
    var hideSpot: (Bool) -> Void = { _ in }
    var pulled: () -> Void = {}
    var closed: () -> Void = {}
    var bare: Bool { model.player.song == nil && model.queue.isEmpty && model.played.isEmpty && model.after.isEmpty }

    private(set) var open = false
    private(set) var small = false
    private(set) var overTop = false
    var topChanged: () -> Void = {}
    private var moving = false, turn = 0, laid = CGSize.zero, radius: CGFloat = 54
    private let shape = UIView(), inside = UIView(), port = UIView(), scroll = Scroll(), probe = UIView()
    private let head = label(.round(34, .bold)), until = label(.digits(17), grey)
    private let nothing = label(.round(20, .bold)), hint = label(.round(16), grey, lines: 0), cross = UIButton(type: .system), save = UIButton(type: .system)
    private let fade = Fade([.clear, .black, .black, .clear], [0, 0.03, 0.94, 1])
    private let tail = UIView(), then = label(.round(17), grey), again = UIButton(type: .system), same = UISwitch()
    private let waves = UIImageView(image: UIImage(systemName: Model.waves, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)))
    private weak var away: UITapGestureRecognizer?
    private let pan = UIPanGestureRecognizer(), press = UILongPressGestureRecognizer()
    private var lines: [Line] = [], runs: [Run] = [], heading: CGFloat?, tall: CGFloat = 0, rest: CGFloat = 0, hold: CGFloat = 0
    private var rows: [Int: Row] = [:], discs: [Int: Disc] = [:]
    /// Holding a song picks it up. Let go where it was, and it offers a menu.
    private let menu = UIButton()
    private var began: CGPoint?
    private var lift: Lift?, swipe: Swipe?, creep: CADisplayLink?, clock: Timer?
    private var flyer: Slab?
    private var leaving: [CALayer] = []

    init() {
        super.init(frame: .zero)
        shape.backgroundColor = .black
        shape.clipsToBounds = true
        shape.layer.cornerCurve = .continuous
        probe.isHidden = true
        probe.cornerConfiguration = .corners(radius: .containerConcentric(minimum: 30))
        until.adjustsFontSizeToFitWidth = true
        until.minimumScaleFactor = 0.6
        head.text = "Up next"
        head.accessibilityTraits = .header
        nothing.text = "Nothing queued"
        nothing.accessibilityTraits = .header
        hint.text = "Hold an album or a song and choose Add to Queue."
        cross.tintColor = .white
        cross.accessibilityLabel = "Close the queue"
        cross.addAction(UIAction { [weak self] _ in self?.pulled() }, for: .touchUpInside)
        save.configuration = .filled()
        save.configuration?.cornerStyle = .capsule
        save.configuration?.baseBackgroundColor = UIColor(white: 1, alpha: 0.14)
        save.configuration?.baseForegroundColor = .white
        save.configuration?.contentInsets = .init(top: 0, leading: 14, bottom: 0, trailing: 14)
        save.configuration?.attributedTitle = AttributedString("Save as Playlist", attributes: AttributeContainer([.font: UIFont.round(15, .semibold, upTo: 19)]))
        save.addAction(UIAction { _ in Touch.tap(); model.question = .name(model.queued) }, for: .touchUpInside)
        scroll.delegate = self
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = true
        scroll.contentInsetAdjustmentBehavior = .never
        port.mask = fade
        port.addSubview(scroll)
        then.numberOfLines = Type.isLarge ? 2 : 1
        waves.tintColor = grey
        waves.contentMode = .center
        again.setImage(UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)), for: .normal)
        again.tintColor = grey
        again.addAction(UIAction { [weak self] _ in self?.another() }, for: .touchUpInside)
        same.onTintColor = .white
        same.thumbTintColor = .black
        same.addAction(UIAction { _ in Touch.step(); model.toggleSimilar() }, for: .valueChanged)
        for v in [waves, then, again, same] { tail.addSubview(v) }
        scroll.addSubview(tail)
        menu.showsMenuAsPrimaryAction = true
        menu.isAccessibilityElement = false
        scroll.insertSubview(menu, at: 0)
        for v in [port, head, until, nothing, hint, cross, save] { inside.addSubview(v) }
        for v in [nothing, hint] { v.alpha = 0 }
        cross.isHidden = true
        shape.addSubview(inside)
        addSubview(probe)
        addSubview(shape)
        let away = UITapGestureRecognizer(target: self, action: #selector(tappedAway))
        away.delegate = self
        addGestureRecognizer(away)
        self.away = away
        pan.addTarget(self, action: #selector(panned))
        pan.delegate = self
        shape.addGestureRecognizer(pan)
        scroll.panGestureRecognizer.require(toFail: pan)
        press.minimumPressDuration = 0.3
        press.addTarget(self, action: #selector(held))
        press.delegate = self
        scroll.addGestureRecognizer(press)
        shape.accessibilityElementsHidden = true
        inside.alpha = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { open && (small || shape.frame.contains(p)) }

    private var button: CGRect { CGRect(x: bounds.width - 64, y: bounds.height - 78, width: 44, height: 44) }
    /// As wide as the whole queue, and only as tall as its words. The close button keeps its place.
    private var card: CGRect {
        let w = full.width, h = 34 + Type.tall(30, 20) + hint.sizeThatFits(CGSize(width: w - 56, height: 999)).height + 40 + button.height + 26
        return CGRect(x: full.minX, y: full.maxY - h, width: w, height: h)
    }
    private var full: CGRect { bounds.insetBy(dx: 8, dy: 8) }
    private var wide: CGFloat { full.width - Self.edge * 2 }
    private var high: CGFloat { port.bounds.height }

    private func put(_ r: CGRect, _ corner: CGFloat, pull: CGFloat = 0) {
        shape.bounds.size = r.size
        shape.center = CGPoint(x: r.midX, y: r.midY)
        shape.layer.cornerRadius = corner
        inside.center = CGPoint(x: bounds.midX - r.minX, y: bounds.midY - r.minY + pull)
        // Pulled down, the list still ends above the controls.
        fade.frame = CGRect(x: 0, y: 0, width: port.bounds.width, height: max(1, high - pull))
        let over = open && r.minY < 30
        if over != overTop { overTop = over; topChanged() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laid else { return }
        laid = bounds.size
        probe.frame = full
        probe.layoutIfNeeded()
        radius = max(30, probe.effectiveRadius(corner: .topLeft))
        let top = max(28, safeAreaInsets.top + 4)
        inside.bounds.size = bounds.size
        head.frame = CGRect(x: 20, y: top, width: bounds.width - 40, height: Type.tall(40, 34))
        let sw = save.intrinsicContentSize.width
        save.frame = CGRect(x: bounds.width - 20 - sw, y: head.frame.midY - 17, width: sw, height: 34)
        head.frame.size.width -= sw + 12
        head.adjustsFontSizeToFitWidth = true
        until.frame = CGRect(x: 20, y: head.frame.maxY, width: bounds.width - 40, height: Type.tall(23, 17))
        port.frame = CGRect(x: full.minX, y: until.frame.maxY + 5, width: full.width, height: max(1, bounds.height - Self.foot - until.frame.maxY - 5))
        nothing.frame = CGRect(x: card.minX + 28, y: card.minY + 28, width: card.width - 56, height: Type.tall(30, 20))
        hint.frame = CGRect(x: card.minX + 28, y: nothing.frame.maxY + 6, width: card.width - 56, height: hint.sizeThatFits(CGSize(width: card.width - 56, height: 999)).height)
        cross.frame = button
        fade.gradient.locations = [0, 4 / high, 1 - 34 / high, 1].map { NSNumber(value: $0) }
        scroll.frame = port.bounds
        put(!open ? button : small ? card : full, !open ? 22 : radius)
        if open { sync() }
    }

    private func plan() {
        let had = runs, now = model.player.song, queue = lift?.order ?? model.queue
        var y: CGFloat = 4
        lines = []
        runs = []
        heading = nil
        func put(_ l: [Queued], _ p: Part, bare: (Int, Int) -> Bool = { _, _ in false }) {
            var i = 0
            while i < l.count {
                let up = lift?.whole == true && lift!.ids.contains(l[i].id)
                var j = i + 1
                while j < l.count, l[j].album.id == l[i].album.id, (lift?.whole == true && lift!.ids.contains(l[j].id)) == up { j += 1 }
                let plain = bare(i, j)
                if !lines.isEmpty { y += p == .now || lines.last!.part == .now ? 8 : 10 }
                if !plain { runs.append(Run(id: l[i].id, album: l[i].album, part: p, y: y, end: y, songs: l[i..<j].map(\.id))) }
                for k in i..<j {
                    let first = k == i && !plain, h: CGFloat = p == .now ? Self.two + 2 : first ? Self.two : Self.plain
                    lines.append(Line(song: l[k], part: p, y: y, height: h, head: first))
                    y += h
                }
                if !plain { runs[runs.count - 1].end = y }
                i = j
            }
        }
        // Songs beside the playing one from its own album need no cover: it has it.
        put(model.played, .played) { i, j in j == model.played.count && model.played[i].album.id == now?.album.id }
        rest = max(0, y - 116)
        if model.played.isEmpty { rest = 0 }
        if let now { put([now], .now) }
        put(queue, .next) { i, _ in i == 0 && now != nil && queue[0].album.id == now?.album.id }
        // The line stays when it's switched off, so the switch is always in the same place.
        if !lines.isEmpty {
            y += 10
            heading = y
            y += Self.tail
            put(model.after, .after)
        }
        tall = y
        // When a run's first song goes, its cover stays for the rest.
        for r in runs where discs[r.id] == nil {
            if let o = had.first(where: { o in o.album.id == r.album.id && discs[o.id] != nil && !runs.contains { $0.id == o.id } && (o.part != .after) == (r.part != .after) }) {
                discs[r.id] = discs.removeValue(forKey: o.id)
                discs[r.id]?.id = r.id
            }
        }
    }

    private var offset: CGFloat { scroll.contentOffset.y }
    private func pinned(_ y: CGFloat) -> CGFloat { min(max(y, offset + 4), offset + high - 36 - Self.two) }
    private func under(_ bottom: CGFloat) -> CGFloat {
        guard let now = lines.first(where: { $0.part == .now }), now.y < offset + 4 else { return 1 }
        return min(1, max(0, (bottom - offset - Self.two + 10) / 14))
    }
    private func dims(_ p: Part) -> Bool { p == .played || p == .after && model.radio == nil }
    private var pulledBy: CGFloat {
        guard let l = lift, let f = lines.first(where: { l.ids.contains($0.song.id) }) else { return 0 }
        return offset + l.finger - l.grab - f.y
    }

    /// Puts the rows and covers near the visible part in their places, and makes the ones that are missing.
    /// In an animation, they move there and the new ones fade in.
    private func place(only: Set<Int>? = nil) {
        guard open || moving else { return }
        let from = offset - 160, to = offset + high + 160, by = pulledBy, up = lift?.ids ?? []
        for l in lines {
            let id = l.song.id, held = up.contains(id), y = l.part == .now ? pinned(l.y) : held ? l.y + by : l.y
            if let only, !only.contains(id) { continue }
            let near = l.part == .now || held || (l.y + l.height > from && l.y < to)
            guard near || rows[id] != nil else { continue }
            let f = CGRect(x: Self.edge, y: y, width: wide, height: l.height)
            if let r = rows[id] { r.lay(f, l.head, l.part == .now, held ? (id == lift?.songs.first?.id, id == lift?.songs.last?.id) : nil, dim: dims(l.part), timed: l.part == .next || l.part == .after) } else {
                let r = Row(l.song)
                UIView.performWithoutAnimation {
                    r.addAction(UIAction { [weak self] _ in self?.tapped(id) }, for: .touchUpInside)
                    r.lay(f, l.head, l.part == .now, held ? (id == lift?.songs.first?.id, id == lift?.songs.last?.id) : nil, dim: dims(l.part), timed: l.part == .next || l.part == .after)
                    r.alpha = 0
                    scroll.addSubview(r)
                }
                rows[id] = r
            }
            rows[id]!.alpha = l.part == .now || held ? 1 : under(y + l.height)
            rows[id]!.say(l.part == .now ? "Now playing" : l.part == .played ? "Played" : l.part == .after ? model.radio == nil ? "Similar" : "From the radio" : "Up next", l.part == .now ? "" : times[id] ?? "")
            rows[id]!.title.alpha = l.part == .now || model.canPlay(l.song.track) ? 1 : 0.45
            rows[id]!.bars.moving = l.part == .now && model.player.playing
        }
        for r in runs {
            let held = !up.isEmpty && r.songs.allSatisfy(up.contains)
            if let only, !held || only.isEmpty { continue }
            let near = r.part == .now || held || (r.end > from && r.y < to)
            guard near || discs[r.id] != nil else { continue }
            let y = r.part == .now ? pinned(r.y) + 6 : held ? r.y + 5 + by : max(r.y + 5, min(offset + (r.part == .played ? 8 : Self.two + 14), r.end - Self.side - 5))
            let f = CGRect(x: Self.edge + Self.gap, y: y, width: Self.side, height: Self.side), strength: CGFloat = dims(r.part) ? 0.45 : 1
            if discs[r.id] == nil {
                let d = Disc(r.id)
                UIView.performWithoutAnimation {
                    d.addAction(UIAction { [weak self, unowned d] _ in self?.tapped(d.id) }, for: .touchUpInside)
                    d.frame = f
                    d.alpha = 0
                    scroll.addSubview(d)
                }
                discs[r.id] = d
            }
            let d = discs[r.id]!
            d.cover.show(r.album)
            d.frame = f
            d.alpha = strength * (r.part == .now || held ? 1 : under(y + Self.side + 5))
            d.layer.zPosition = held ? 7 : r.part == .now ? 4 : 2
            d.isHidden = r.part == .now && flyer != nil
        }
        guard only == nil else { return }
        tail.isHidden = heading == nil
        if let h = heading { tail.frame = CGRect(x: Self.edge, y: h, width: wide, height: Self.tail) }
        let radio = model.radio, x: CGFloat = radio == nil ? Self.gap : Self.gap + 33
        then.text = radio.map { "\($0.name) radio" } ?? "Similar"
        same.accessibilityLabel = then.text
        again.accessibilityLabel = radio == nil ? "Find something else similar" : "Pick other songs"
        waves.isHidden = radio == nil
        waves.frame = CGRect(x: Self.gap, y: 0, width: 24, height: Self.tail)
        then.frame = CGRect(x: x, y: 0, width: wide - 122 - x, height: Self.tail)
        same.sizeToFit()
        same.center = CGPoint(x: wide - Self.gap - same.bounds.width / 2, y: Self.tail / 2)
        again.frame = CGRect(x: same.frame.minX - 50, y: Self.tail / 2 - 22, width: 44, height: 44)
        again.alpha = model.goesOn ? 1 : 0
        if same.isOn != model.goesOn { same.setOn(model.goesOn, animated: open && !moving) }
    }

    private func sweep() {
        let from = offset - 160, to = offset + high + 160
        var keep = Set<Int>(), kept = Set<Int>()
        if open || moving {
            for l in lines where l.part == .now || lift?.ids.contains(l.song.id) == true || (l.y + l.height > from && l.y < to) { keep.insert(l.song.id) }
            for r in runs where r.part == .now || (r.end > from && r.y < to) || lift != nil { kept.insert(r.id) }
        }
        for (id, r) in rows where !keep.contains(id) { r.removeFromSuperview(); rows[id] = nil }
        for (id, d) in discs where !kept.contains(id) { d.removeFromSuperview(); discs[id] = nil }
    }

    private var times: [Int: String] = [:]
    private func write() {
        var at = Date.now.addingTimeInterval(model.player.left)
        func text(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        times = [:]
        // Only what's near the visible part is written out. The rest only adds to the time.
        let from = offset - high, to = offset + high * 2
        var end = at
        for l in lines where l.part == .next || l.part == .after {
            if l.y > from, l.y < to { times[l.song.id] = text(at) }
            at += Double(l.song.track.ms) / 1000
            if l.part == .next { end = at }
        }
        let n = model.queue.count
        save.isEnabled = !model.queued.isEmpty
        until.text = n > 0 ? "\(n.formatted()) song\(n == 1 ? "" : "s"), until \(text(end))" : model.player.song == nil ? "Nothing queued" : model.radio != nil && model.goesOn ? "Keeps going" : "This is the last song"
        for (id, r) in rows { if let t = times[id] { r.time.text = t } }
    }

    private func size() {
        scroll.contentSize = CGSize(width: full.width, height: max(tall + 60, max(rest, hold) + high))
    }

    /// The queue changed. Songs move to their new places, and anything new fades in.
    func sync(turning: Bool = false) {
        guard open, !small, laid != .zero else { return }
        let home = abs(offset - rest) < 2, turning = turning && !model.calm
        if let l = lift, !l.ids.isSubset(of: model.queue.map(\.id)) { drop(false) } else if let l = lift {
            let rest = model.queue.filter { !l.ids.contains($0.id) }
            lift = pick(l.ids, l.songs, rest, l.whole, l.grab, l.finger, at: min(l.to, rest.count))
        }
        if turning { hold = offset }
        let old = turning ? take() : [], had = lines
        plan()
        write()
        let ids = Set(lines.map(\.song.id)), firsts = Set(runs.map(\.id))
        // The first song in view that's still in the list keeps its place, so removing what's above it doesn't lose where you were.
        let stay = home || lift != nil ? nil : had.first { $0.part != .now && $0.y > offset + Self.two + 2 && ids.contains($0.song.id) }
        let shift = stay.flatMap { s in lines.first { $0.song.id == s.song.id && $0.part == s.part }.map { $0.y - s.y } } ?? 0
        let mine = turn
        spring(0.42) { [self] in
            size()
            // Songs move on by themselves while you're looking at what's next. Scrolled anywhere else, the list stays put.
            if !scroll.isTracking, !scroll.isDecelerating { scroll.contentOffset.y = home && lift == nil ? rest : max(0, min(offset + shift, scroll.contentSize.height - high)) }
            place()
            for (id, r) in rows where !ids.contains(id) { r.alpha = 0 }
            for (id, d) in discs where !firsts.contains(id) { d.alpha = 0 }
        } done: { [weak self] in if let self, mine == turn, !scroll.isTracking { sweep() } }
        if turning { turnOver(old) }
    }

    override func updateProperties() {
        super.updateProperties()
        let on = model.player.playing
        if let s = model.player.song { rows[s.id]?.bars.moving = on }
    }

    func scrollViewDidScroll(_ s: UIScrollView) {
        guard open || moving else { return }
        if s.isTracking || s.isDecelerating { sweep(); write() }
        place()
    }

    func pressed(_ on: Bool) { if !open, !moving { spring(on ? 0.12 : 0.34, on ? 0 : 0.2) { self.shape.transform = on ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity } } }

    func landed() { if !open, !moving { shape.layer.spring("transform.scale", 1.28, 1, time: 0.5, bounce: 0.35) } }

    func set(_ on: Bool) {
        guard on != open, laid != .zero else { return }
        if on {
            // Closing into the button, it can still change its mind.
            if !moving || !bare { small = bare }
            for v in [head, until, port, save] { v.isHidden = small }
            if model.offline { save.isHidden = true }
            cross.isHidden = !small
        }
        open = on
        turn += 1
        moving = true
        hold = 0
        let mine = turn
        shape.accessibilityElementsHidden = !on
        Frames.watch(on ? "queue opens" : "queue closes")
        clock?.invalidate()
        clock = on && !small ? Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.write() } } : nil
        if small { on ? unfold(mine) : fold(mine) } else { on ? grow(mine) : shrink(mine) }
    }

    private func unfold(_ mine: Int) {
        UIView.performWithoutAnimation {
            shape.transform = .identity
            inside.alpha = 1
            icon("list.bullet", false)
        }
        if model.calm {
            UIView.performWithoutAnimation { put(card, radius); icon("xmark", false); shape.alpha = 0; for v in [nothing, hint] { v.alpha = 1 } }
            UIView.animate(withDuration: 0.16) { self.shape.alpha = 1 } completion: { _ in if mine == self.turn { self.moving = false } }
            return
        }
        icon("xmark")
        for (i, v) in [nothing, hint].enumerated() {
            UIView.performWithoutAnimation { v.alpha = 0; v.transform = CGAffineTransform(translationX: 14, y: 22) }
            spring(0.4, 0.12, after: (0.14 + 0.03 * Double(i)) * slow) { v.alpha = 1; v.transform = .identity }
        }
        spring(0.42, 0.2) { self.put(self.card, self.radius) } done: { [weak self] in if let self, mine == turn { moving = false } }
    }

    private func fold(_ mine: Int) {
        if model.calm {
            UIView.animate(withDuration: 0.16) { self.shape.alpha = 0 } completion: { _ in
                guard mine == self.turn else { return }
                self.end()
                self.put(self.button, 22)
                self.shape.alpha = 1
            }
            return
        }
        icon("list.bullet")
        UIView.animate(withDuration: 0.11 * slow, delay: 0, options: .beginFromCurrentState) { for v in [self.nothing, self.hint] { v.alpha = 0 } }
        spring(0.36) { self.put(self.button, 22) } done: { [weak self] in if let self, mine == turn { end() } }
    }

    private func icon(_ name: String, _ moves: Bool = true) {
        let i = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        guard moves, let v = cross.imageView else { return cross.setImage(i, for: .normal) }
        UIView.transition(with: v, duration: 0.2 * slow, options: .transitionCrossDissolve) { self.cross.setImage(i, for: .normal); self.cross.layoutIfNeeded() }
    }

    private func grow(_ mine: Int) {
        let fresh = rows.isEmpty, from = model.calm ? nil : spot()
        UIView.performWithoutAnimation {
            shape.transform = .identity
            plan()
            size()
            if fresh { scroll.contentOffset.y = max(0, min(rest, scroll.contentSize.height - high)) }
            write()
            place()
        }
        if model.calm {
            UIView.performWithoutAnimation { put(full, radius); inside.alpha = 1; shape.alpha = 0 }
            UIView.animate(withDuration: 0.16) { self.shape.alpha = 1 } completion: { _ in if mine == self.turn { self.moving = false } }
            return
        }
        inside.alpha = 1
        let near = rows.values.map { $0 as UIView } + discs.values.filter { flyer == nil || !$0.isHidden } + [tail]
        if fresh {
            for v in near {
                let d = min(1, max(0, (high - (v.frame.minY - offset)) / high)), to = v.alpha, now = v === nowDisc && from != nil
                guard !now else { continue }
                UIView.performWithoutAnimation {
                    v.transform = CGAffineTransform(translationX: 10 + 40 * (1 - d), y: 50 + 60 * (1 - d))
                    v.alpha = 0
                }
                spring(0.46, 0.16, after: 0.04 + 0.09 * d) { v.transform = .identity; v.alpha = to }
            }
            for v in [head, until] {
                UIView.performWithoutAnimation { v.alpha = 0 }
                UIView.animate(withDuration: 0.2 * slow, delay: 0.13 * slow) { v.alpha = 1 }
            }
        } else {
            spring(0.3) { for v in near { v.transform = .identity }; for v in [self.head, self.until] { v.alpha = 1 }; self.place() }
        }
        spring(0.46, 0.16) { self.put(self.full, self.radius) } done: { [weak self] in
            guard let self, mine == turn else { return }
            moving = false
            sweep()
        }
        if let from, let d = nowDisc {
            hideSpot(true)
            fly(from: from, to: scroll.convert(d.frame, to: inside), time: 0.46, bounce: 0.16) { [weak self] in
                guard let self, mine == turn else { return }
                flyer?.removeFromSuperview()
                flyer = nil
                nowDisc?.isHidden = false
            }
        }
    }

    private func shrink(_ mine: Int) {
        if lift != nil { drop(false) }
        clear()
        if model.calm {
            UIView.animate(withDuration: 0.16) { self.shape.alpha = 0 } completion: { _ in
                guard mine == self.turn else { return }
                self.end()
                self.put(self.button, 22)
                self.shape.alpha = 1
            }
            hideSpot(false)
            return
        }
        let d = nowDisc
        if let to = spot(), let d {
            hideSpot(true)
            fly(from: scroll.convert(d.frame, to: self), to: to, time: 0.42, bounce: 0) { [weak self] in
                guard let self, mine == turn else { return }
                hideSpot(false)
                flyer?.removeFromSuperview()
                flyer = nil
            }
        } else { hideSpot(false) }
        UIView.animate(withDuration: 0.11 * slow, delay: 0, options: .beginFromCurrentState) { [self] in
            for r in rows.values { r.alpha = 0 }
            for d in discs.values { d.alpha = 0 }
            for v in [head, until, tail] { v.alpha = 0 }
        }
        spring(0.42) { self.put(self.button, 22) } done: { [weak self] in if let self, mine == turn { end() } }
    }

    private func end() {
        moving = false
        for r in rows.values { r.removeFromSuperview() }
        for d in discs.values { d.removeFromSuperview() }
        rows = [:]
        discs = [:]
        tail.alpha = 1
        inside.alpha = 0
        for v in [nothing, hint] { v.alpha = 0 }
        closed()
    }

    private var nowDisc: Disc? { model.player.song.flatMap { discs[$0.id] } }

    /// Room's cover and the playing song's cover are the same cover.
    private func fly(from: CGRect, to: CGRect, time: Double, bounce: CGFloat, _ done: @escaping () -> Void) {
        guard let a = model.player.song?.album else { return done() }
        let big = max(from.width, to.width)
        let s = flyer ?? {
            let s = Slab()
            UIView.performWithoutAnimation {
                s.cover.show(a, sharp: true)
                s.bounds.size = CGSize(width: big, height: big)
                s.center = CGPoint(x: from.midX, y: from.midY)
                s.transform = CGAffineTransform(scaleX: from.width / big, y: from.width / big)
                s.corner = coverCorner * big / from.width
                s.layer.shadowOpacity = from.width > to.width ? 0.34 : 0
                addSubview(s)
                s.layoutIfNeeded()
            }
            flyer = s
            return s
        }()
        nowDisc?.isHidden = true
        let k = to.width / s.bounds.width
        spring(time, bounce) {
            s.center = CGPoint(x: to.midX, y: to.midY)
            s.transform = CGAffineTransform(scaleX: k, y: k)
            s.corner = coverCorner / k
            s.layer.shadowOpacity = to.width > 60 ? 0.34 : 0
        } done: { done() }
    }

    private func tapped(_ id: Int) {
        guard open, lift == nil, swipe == nil, let i = model.line.firstIndex(where: { $0.id == id }) else { return }
        Touch.tap()
        model.jump(i)
    }

    private func another() {
        if !model.calm { again.imageView?.layer.spring("transform.rotation.z", -2 * Double.pi, 0, time: 0.6, bounce: 0.1) }
        Touch.tap()
        model.refresh()
    }

    private func hit(_ p: CGPoint) -> (ids: [Int], part: Part, cover: Bool)? {
        func at(_ r: CGRect) -> Bool { r.contains(p) }
        let now = lines.first { $0.part == .now }
        if let now, let r = rows[now.song.id], at(r.frame) { return ([now.song.id], .now, false) }
        if let r = runs.first(where: { discs[$0.id].map { at($0.frame.insetBy(dx: -6, dy: -4)) } ?? false }) { return (r.songs, r.part, true) }
        return lines.first { l in rows[l.song.id].map { at($0.frame) } ?? false }.map { ([$0.song.id], $0.part, false) }
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard open else { return false }
        if g === away { return small && !shape.frame.contains(g.location(in: self)) }
        if small { return g === pan && pan.velocity(in: self).y > 0 }
        if g === press { return swipe == nil && !scroll.isDecelerating && hit(press.location(in: scroll))?.part != nil }
        guard g === pan, lift == nil, swipe == nil else { return g !== pan }
        let v = pan.velocity(in: self), p = pan.location(in: self)
        if v.x < 0, abs(v.x) > abs(v.y) * 1.2 {
            guard port.frame.contains(p), let h = hit(pan.location(in: scroll)) else { return false }
            let r = h.ids.compactMap { rows[$0] }
            // A song that has the cover to itself takes it along.
            let covers = runs.filter { h.cover || $0.songs.count == 1 ? $0.songs == h.ids : false }.compactMap { discs[$0.id] }
            swipe = Swipe(ids: Set(h.ids), part: h.part, views: covers + r.map(\.body), bins: r.map(\.bin), far: min(90, max(30, p.x * 0.6)))
            return true
        }
        return v.y > abs(v.x) && (offset <= 0 || p.y < port.frame.minY)
    }

    @objc private func tappedAway() { pulled() }

    @objc private func panned() {
        let t = pan.translation(in: self), v = pan.velocity(in: self), over = pan.state != .began && pan.state != .changed
        if small {
            guard over else { return UIView.performWithoutAnimation { put(card.offsetBy(dx: 0, dy: max(0, t.y) * 0.3), radius, pull: max(0, t.y) * 0.3) } }
            if pan.state == .ended, t.y > 50 || v.y > 500 { return pulled() }
            return spring(0.42, 0.16) { self.put(self.card, self.radius) }
        }
        if let s = swipe {
            let still = s.part == .now, x = min(0, still ? t.x * 0.2 : t.x)
            for v in s.views { v.transform = CGAffineTransform(translationX: x, y: 0) }
            if !still { for b in s.bins { b.alpha = min(1, max(0, (-x - 16) / (s.far - 16))) } }
            if !still, (x < -s.far) != s.armed { swipe?.armed.toggle(); Touch.step() }
            guard over else { return }
            swipe = nil
            guard pan.state == .ended, !still, x < -s.far || (v.x < -700 && x < -20) else {
                return spring(0.42) { for v in s.views { v.transform = .identity }; for b in s.bins { b.alpha = 0 } }
            }
            for (i, view) in s.views.enumerated() {
                spring(0.34, after: 0.014 * Double(min(i, 12))) { view.transform = CGAffineTransform(translationX: -self.bounds.width, y: 0) }
            }
            for b in s.bins { UIView.animate(withDuration: 0.12) { b.alpha = 0 } }
            // The rest close up while it's still leaving.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12 * slow) { model.remove(s.ids) }
            return
        }
        let u = max(0, t.y), g = min(u * 0.05, 14), r = CGRect(x: full.minX + g, y: full.minY + u, width: full.width - 2 * g, height: max(170, full.height - u))
        guard over else { return UIView.performWithoutAnimation { put(r, radius, pull: u) } }
        if pan.state == .ended, u > 110 || v.y > 900 { return pulled() }
        spring(0.46, 0.16) { self.put(self.full, self.radius) }
    }

    private func pick(_ ids: Set<Int>, _ songs: [Queued], _ rest: [Queued], _ whole: Bool, _ grab: CGFloat, _ finger: CGFloat, at to: Int) -> Lift {
        // Where the others would be without it, so the gap doesn't flicker as they move.
        lift = Lift(ids: ids, songs: songs, rest: rest, mids: [], whole: whole, grab: grab, finger: finger, order: rest, to: to)
        plan()
        let mids = lines.filter { $0.part == .next }.map { $0.y + $0.height / 2 }
        return Lift(ids: ids, songs: songs, rest: rest, mids: mids, whole: whole, grab: grab, finger: finger, order: Array(rest[..<to]) + songs + Array(rest[to...]), to: to)
    }

    @objc private func held() {
        switch press.state {
        case .began:
            guard let h = hit(press.location(in: scroll)) else { return }
            guard h.part == .next else { return offer(h.ids, h.part) }
            guard let first = lines.first(where: { $0.song.id == h.ids[0] }) else { return }
            began = press.location(in: self)
            let ids = Set(h.ids), y = press.location(in: scroll).y, songs = model.queue.filter { ids.contains($0.id) }, rest = model.queue.filter { !ids.contains($0.id) }
            guard let at = model.queue.firstIndex(where: { ids.contains($0.id) }), !songs.isEmpty else { return }
            Touch.tap()
            scroll.panGestureRecognizer.isEnabled = false
            lift = pick(ids, songs, rest, h.cover, y - first.y, y - offset, at: at)
            plan()
            spring(0.3, 0.2) { self.place() }
            creep = CADisplayLink(target: self, selector: #selector(crept))
            creep?.add(to: .main, forMode: .common)
        case .changed:
            let p = press.location(in: self)
            if let b = began, hypot(p.x - b.x, p.y - b.y) > 8 { began = nil }
            lift?.finger = press.location(in: scroll).y - offset
            drag()
        default:
            let still = began != nil && press.state == .ended ? lift.map { $0.songs.map(\.id) } : nil
            began = nil
            if lift != nil { drop(press.state == .ended) }
            if let still { offer(still, .next) }
        }
    }

    private func offer(_ ids: [Int], _ part: Part) {
        let l = lines.filter { ids.contains($0.song.id) }, all = Set(ids), tracks = l.map(\.song.track)
        func act(_ t: String, _ i: String, _ a: UIMenuElement.Attributes = [], _ f: @escaping () -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: i), attributes: a) { _ in f() } }
        let next = part == .now ? [] : [act("Play Next", "text.insert") { model.playNext(all) }]
        let away = part == .now ? [] : [act("Remove", "trash", .destructive) { model.remove(all) }]
        let groups = [next, model.adding { tracks }, away].filter { !$0.isEmpty }
        guard !groups.isEmpty, let f = rows[ids[0]]?.frame else { return }
        menu.menu = UIMenu(children: groups.flatMap(\.self))
        menu.frame = f
        Touch.tap()
        menu.performPrimaryAction()
    }

    @objc private func crept() {
        guard let l = lift else { return }
        let top = 90 - l.finger, low = l.finger - (high - 70), by = top > 0 ? -min(top, 60) / 7 : low > 0 ? min(low, 60) / 7 : 0
        let y = max(0, min(scroll.contentSize.height - high, offset + by))
        guard by != 0, y != offset else { return }
        scroll.contentOffset.y = y
        sweep()
        drag()
    }

    private func drag() {
        guard var l = lift else { return }
        let top = offset + l.finger - l.grab, to = l.mids.partitioned { $0 < top }
        guard to != l.to else { return place(only: l.ids) }
        Touch.step()
        l.to = to
        l.order = Array(l.rest[..<to]) + l.songs + Array(l.rest[to...])
        lift = l
        plan()
        write()
        UIView.performWithoutAnimation { place(only: l.ids) }
        spring(0.28) { self.place() }
    }

    private func drop(_ keep: Bool) {
        creep?.invalidate()
        creep = nil
        scroll.panGestureRecognizer.isEnabled = true
        guard let l = lift else { return }
        lift = nil
        let was = model.queue
        if keep { Touch.tap(); model.move(l.ids, to: l.to) }
        // Nothing moved, so the queue won't say so itself.
        if model.queue == was, open { plan(); spring(0.42) { self.place() } }
    }

    private struct Old { let layer: CALayer, y: CGFloat, alpha: Float, cover: Bool }

    private func take() -> [Old] {
        clear()
        var l: [Old] = []
        for a in lines where a.part == .after { if let r = rows.removeValue(forKey: a.song.id) { l.append(Old(layer: r.layer, y: a.y, alpha: r.layer.presentation()?.opacity ?? 1, cover: false)) } }
        for r in runs where r.part == .after { if let d = discs.removeValue(forKey: r.id) { l.append(Old(layer: d.layer, y: r.y, alpha: Float(d.alpha), cover: true)) } }
        leaving = l.map(\.layer)
        return l
    }

    private func clear() {
        for l in leaving { if let v = l.delegate as? UIView { v.removeFromSuperview() } else { l.removeFromSuperlayer() } }
        leaving = []
    }

    private func turnOver(_ old: [Old]) {
        let view = (offset - 40)...(offset + high), now = CACurrentMediaTime(), top = (heading ?? 0) + Self.tail
        let going = old.filter { !$0.cover && view.contains($0.y) }, coming = lines.filter { $0.part == .after }.compactMap { a in rows[a.song.id].map { (y: a.y, row: $0) } }.filter { view.contains($0.y) }
        let soft = Blurred.words(going.compactMap { ($0.layer.delegate as? Row)?.words.layer } + coming.map(\.row.words.layer))
        guard soft.count == going.count + coming.count else { return clear() }
        func wait(_ y: CGFloat) -> Double { 0.06 + Double(max(0, y - max(top, offset))) / 42 * 0.045 }
        func run(_ l: CALayer, _ key: String, _ values: [Any], at times: [NSNumber]? = nil, _ long: Double, _ after: Double, curve: CAMediaTimingFunction? = nil) {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = values
            a.keyTimes = times
            a.duration = long * slow
            a.beginTime = now + after * slow
            a.fillMode = .both
            a.timingFunction = curve
            l.add(a, forKey: "turn." + key)
        }
        let glide = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        /// The soft copy of a row's words. It travels with them, so the two never show side by side.
        func mist(_ y: CGFloat, _ soft: [CGImage], _ from: CGFloat, _ to: CGFloat, _ after: Double, _ long: Double, peak: Float) {
            guard let first = soft.first else { return }
            let l = CALayer()
            l.anchorPoint = .zero
            l.frame = CGRect(x: Self.edge, y: y - CGFloat(Blurred.pad), width: CGFloat(first.width * 2), height: CGFloat(first.height * 2))
            l.zPosition = 1
            l.opacity = 0
            scroll.layer.addSublayer(l)
            leaving.append(l)
            run(l, "contents", soft, long, after)
            run(l, "opacity", [0, peak, 0], at: [0, 0.4, 1], long, after)
            run(l, "transform.translation.y", [from, to], long, after, curve: glide)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mine = turn
        let covers = runs.filter { $0.part == .after && $0.end > view.lowerBound && $0.y < view.upperBound }.compactMap { r in discs[r.id].map { (y: r.y, disc: $0) } }, were = old.filter { $0.cover && (model.radio == nil || view.contains($0.y)) }
        for o in old {
            if o.cover {
                if covers.isEmpty { run(o.layer, "opacity", [o.alpha, 0], 0.2, model.radio == nil ? 0.12 : wait(o.y)) } else { o.layer.isHidden = true }
                continue
            }
            run(o.layer, "transform.translation.y", [0, -5], 0.4, wait(o.y), curve: glide)
            run(o.layer, "opacity", [o.alpha, 0], 0.2, wait(o.y))
        }
        for (o, s) in zip(going, soft) { mist(o.y, s, 0, -5, wait(o.y), 0.4, peak: 0.6) }
        for (c, s) in zip(coming, soft.dropFirst(going.count)) {
            mist(c.y, s.reversed(), 5, 0, wait(c.y) + 0.14, 0.5, peak: 1)
            let after = wait(c.y) + 0.26
            c.row.layer.removeAnimation(forKey: "opacity")
            run(c.row.layer, "transform.translation.y", [5, 0], 0.5, after - 0.12, curve: glide)
            run(c.row.layer, "opacity", [0, 1, 1], at: [0, 0.22, 1], 0.95, after)
            run(c.row.words.layer, "opacity", [1, 1, dims(.after) ? 0.5 : 1], at: [0, 0.4, 1], 0.95, after)
        }
        let rest: Float = dims(.after) ? 0.45 : 1
        for (i, c) in covers.enumerated() {
            let cover = c.disc, was = were[safe: i], after = max(0, wait(c.y) - 0.06)
            let from = (was?.layer.delegate as? Disc)?.cover.album.flatMap { model.art.ready($0, ArtStore.small) }, to = cover.cover.album.flatMap { model.art.ready($0, ArtStore.small) }
            let steps = Blurred.steps(from) + Blurred.steps(to).reversed()
            if steps.count > 1 { run(cover.cover.layer, "contents", steps, 0.62, after, curve: CAMediaTimingFunction(name: .easeOut)) }
            cover.layer.removeAnimation(forKey: "opacity")
            run(cover.layer, "opacity", [from == nil ? 0 : rest, 1, 1, rest], at: [0, 0.22, 0.4, 1], 0.95, after)
        }
        for l in leaving where l.delegate is UIView { l.opacity = 0 }
        CATransaction.commit()
        let gone = leaving
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9 * slow) { [weak self] in
            for l in gone { if let v = l.delegate as? UIView { v.removeFromSuperview() } else { l.removeFromSuperlayer() } }
            if let self, mine == turn { leaving.removeAll { l in gone.contains { $0 === l } } }
        }
    }
}

/// Lets a touch on a song become a scroll.
private final class Scroll: UIScrollView {
    override func touchesShouldCancel(in v: UIView) -> Bool { true }
}

private final class Disc: UIControl {
    var id: Int
    let cover = CoverView()
    init(_ id: Int) {
        self.id = id
        super.init(frame: .zero)
        cover.isUserInteractionEnabled = false
        addSubview(cover)
        isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { spring(0.2) { self.cover.alpha = self.isHighlighted ? 0.6 : 1 } } } }
    override func layoutSubviews() { super.layoutSubviews(); cover.frame = bounds }
}

private final class Row: UIControl {
    static var one: CGFloat { Type.tall(22, 17) }
    static var other: CGFloat { Type.tall(19, 15) }
    let id: Int, track: Track, body = UIView(), words = UIView(), bin = UIImageView(image: UIImage(systemName: "trash.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18)))
    let title = label(.round(17, .semibold)), sub = label(.round(15), grey), time = label(.digits(15), grey), bars = Bars()

    init(_ q: Queued) {
        (id, track) = (q.id, q.track)
        super.init(frame: .zero)
        title.text = q.track.title
        sub.text = q.artist
        time.textAlignment = .right
        bars.colour = .white
        bin.tintColor = grey
        bin.contentMode = .center
        bin.alpha = 0
        body.isUserInteractionEnabled = false
        body.layer.cornerCurve = .continuous
        body.layer.shadowColor = UIColor.black.cgColor
        body.layer.shadowRadius = 13
        body.layer.shadowOffset = CGSize(width: 0, height: 10)
        for v in [title, sub, time, bars] { words.addSubview(v) }
        body.addSubview(words)
        addSubview(bin)
        addSubview(body)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { spring(0.2) { self.body.alpha = self.isHighlighted ? 0.6 : 1 } } } }

    /// What VoiceOver can do instead of dragging and swiping.
    private func offer(_ part: String) {
        guard part != offered else { return }
        offered = part
        let id = id, track = track
        func act(_ n: String, _ f: @escaping () -> Void) -> UIAccessibilityCustomAction { UIAccessibilityCustomAction(name: n) { _ in f(); return true } }
        func step(_ by: Int) { if let i = model.queue.firstIndex(where: { $0.id == id }) { model.move([id], to: i + by) } }
        accessibilityCustomActions = part == "Now playing" ? [] : [act("Play Next") { model.playNext([id]) }] + (model.offline ? [] : [act("Add to Playlist") { model.adding = [track] }]) + (part == "Up next" ? [act("Move Up") { step(-1) }, act("Move Down") { step(1) }] : []) + [act("Remove") { model.remove([id]) }]
    }
    private var offered = ""

    func say(_ part: String, _ when: String) { offer(part); accessibilityLabel = ["\(title.text!), \(sub.text!)", part, when].filter { !$0.isEmpty }.joined(separator: ", "); if !when.isEmpty { time.text = when } }

    func lay(_ f: CGRect, _ head: Bool, _ now: Bool, _ up: (first: Bool, last: Bool)?, dim: Bool, timed: Bool) {
        let w = f.width, h = f.height, two = head || now, x: CGFloat = 66, timed = timed && !Type.isLarge, tw = Type.tall(80, 15), right: CGFloat = 8 + (now ? 24 : timed ? tw + 2 : 0)
        layer.zPosition = up != nil ? 6 : now ? 3 : 1
        bounds.size = f.size
        center = CGPoint(x: f.midX, y: f.midY)
        bin.frame = CGRect(x: w - 60, y: 0, width: 50, height: h)
        // A swipe moves the body sideways, so only its size is set here.
        body.bounds.size = f.size
        body.center = CGPoint(x: w / 2, y: h / 2)
        body.backgroundColor = now || up != nil ? UIColor(white: 0.15, alpha: 1) : UIColor(white: 0.15, alpha: 0)
        body.layer.cornerRadius = 14
        var corners: CACornerMask = []
        if up?.first != false { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if up?.last != false { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        body.layer.maskedCorners = corners
        body.layer.shadowOpacity = up?.last == true ? 0.8 : 0
        body.layer.shadowPath = up?.last == true ? UIBezierPath(roundedRect: CGRect(origin: .zero, size: f.size), cornerRadius: 14).cgPath : nil
        words.frame = CGRect(origin: .zero, size: f.size)
        words.alpha = dim ? 0.5 : 1
        title.frame = CGRect(x: x, y: two ? h / 2 - (Self.one + Self.other - 1) / 2 : (h - Self.one) / 2, width: max(0, w - x - right), height: Self.one)
        sub.frame = CGRect(x: x, y: h / 2 - (Self.one + Self.other - 1) / 2 + Self.one - 1, width: max(0, w - x - right), height: Self.other)
        sub.alpha = two ? 1 : 0
        time.frame = CGRect(x: w - 8 - tw, y: 0, width: tw, height: h)
        time.alpha = timed ? 1 : 0
        bars.frame.origin = CGPoint(x: w - 25, y: h / 2 - 8)
        bars.alpha = now ? 1 : 0
    }
}
