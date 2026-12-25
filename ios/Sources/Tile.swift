import UIKit

final class TileCell: UICollectionViewCell {
    private var covers: [CoverView] = []
    private let box = UIView(), title = label(.round(14, .semibold)), sub = label(.round(13), grey), note = label(.round(16))
    private let wash = UIImageView()
    private(set) var entry: Entry?
    /// Four empty places and a plus.
    private lazy var blank: UIView = {
        let v = UIView(), plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .medium)))
        for _ in 0..<4 { let q = UIView(); q.backgroundColor = UIColor(white: 0.13, alpha: 1); v.addSubview(q) }
        plus.tintColor = UIColor(white: 0.82, alpha: 1)
        plus.contentMode = .center
        v.addSubview(plus)
        return v
    }()
    private let veil = UIView(), dark = CALayer()
    private var keeps = false, missing = 0.0, blankMade = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        wash.layer.cornerRadius = 16
        wash.layer.cornerCurve = .continuous
        wash.clipsToBounds = true
        for v in [wash, box, veil, title, sub, note] { contentView.addSubview(v) }
        dark.backgroundColor = UIColor(white: 0, alpha: 0.66).cgColor
        veil.layer.addSublayer(dark)
        veil.layer.cornerRadius = coverCorner
        veil.layer.cornerCurve = .continuous
        veil.clipsToBounds = true
        veil.isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    private static var lines: Int { Type.isLarge ? 2 : 1 }
    static var under: CGFloat { 7 + Type.tall(18, 14) * CGFloat(lines) + Type.tall(17, 13) }
    static var hero: CGFloat { 22 + Type.tall(80, 22) + Type.tall(42, 16) }
    static var wide: CGFloat { Type.isLarge ? 164 : 124 }

    var source: UIView { entry?.look == .hero || entry?.look == .cover || entry?.look == .face ? covers[0] : box }

    /// Where the covers of Home's first two rows go, one from each in turn, before there's a page. `top` is the safe area's.
    static func places(_ top: CGFloat) -> (Int) -> CGRect {
        let first = top + HeadCell.high + 14, name = 29 + Type.tall(27, 22), row = first + hero + name, next = row + wide + 4 + under + name
        return { n in
            if n == 0 { return CGRect(x: 36, y: first + (hero - 112) / 2, width: 112, height: 112) }
            return CGRect(x: 20 + CGFloat(n % 2 == 0 ? n / 2 - 1 : n / 2) * (wide + 14), y: n % 2 == 0 ? row : next, width: wide, height: wide)
        }
    }

    /// The cover is still in the air. The rest follows once it lands, `after` seconds from now.
    func wait(_ after: Double) {
        covers[0].isHidden = true
        for c in covers.dropFirst() { c.layer.fade(from: 0, to: 1, 0.25, after: after + 0.06) }
        for l in [title, sub, note] { l.layer.fade(from: 0, to: 1, 0.3, after: after + (entry?.look == .hero ? 0.16 : 0)) }
        guard entry?.look == .hero else { return }
        let m = CALayer(), all = contentView.bounds
        m.backgroundColor = UIColor.black.cgColor
        m.cornerRadius = 16
        m.anchorPoint = CGPoint(x: 0, y: 0.5)
        m.position = CGPoint(x: 0, y: all.midY)
        m.bounds = CGRect(origin: .zero, size: all.size)
        wash.layer.mask = m
        m.spring("bounds.size.width", 144, all.width, time: 0.45, after: after)
        wash.layer.fade(from: 0, to: 1, 0.2, after: after - 0.08)
    }
    /// Copies of the picture and of the words, to blend into what comes next.
    func ghosts() -> (cover: UIView?, words: UIView?) {
        let all = contentView.bounds, line = min(box.frame.maxY, all.height)
        func copy(_ r: CGRect) -> UIView? {
            let v = r.height > 0 ? contentView.resizableSnapshotView(from: r, afterScreenUpdates: false, withCapInsets: .zero) : nil
            v?.frame = r
            return v
        }
        return (copy(CGRect(x: 0, y: 0, width: all.width, height: line)), copy(CGRect(x: 0, y: line, width: all.width, height: all.height - line)))
    }
    func blendIn() {
        box.layer.fade(from: 0, to: 1, 0.26)
        for l in [title, sub] { l.layer.fade(from: 0, to: 1, 0.2, after: 0.08) }
    }
    func land() { covers.first?.isHidden = false; wash.layer.mask = nil }
    var front: UIView { covers[0] }
    var photo: UIImage? { entry?.photo == nil ? nil : covers[0].image }

    override func updateProperties() {
        super.updateProperties()
        guard keeps, let e = entry else { return }
        let (left, words) = arriving(e.go), was = missing
        missing = left
        sub.text = words ?? e.sub
        accessibilityLabel = [e.title, e.sub, words].compactMap(\.self).joined(separator: ", ").replacingOccurrences(of: dot, with: ", ")
        lower()
        if was > 0, left == 0, !model.calm { box.layer.spring("transform.scale", 1.06, 1, time: 0.5, bounce: 0.4) }
    }

    private func arriving(_ g: Go) -> (Double, String?) {
        let d = model.downloads
        if case .artist(let a) = g { return left(d.state(radio: a), d.progress(radio: a)) }
        guard case .record(let r) = g else {
            let l = model.picked, here = l.count { d.mark($0) == .here }
            return (0, here == l.count ? nil : Say.of(here, Say.songs(l.count)))
        }
        return left(d.state(r), d.progress(r))
    }

    private func left(_ s: Downloads.State, _ p: Double) -> (Double, String?) {
        let left = max(0.001, 1 - p)
        return switch s {
        case .none, .done: (0, nil)
        case .going(let n, let all): (left, Say.of(n, all))
        case .waiting: (left, model.downloads.needsWiFi ? Say.waitingWiFi : Say.waiting)
        case .stuck: (left, Say.couldntFinish)
        case .full: (left, Say.noSpace)
        }
    }

    private func lower() { dark.frame = CGRect(x: 0, y: 0, width: veil.bounds.width, height: veil.bounds.height * missing) }

    func show(_ e: Entry, keeps k: Bool = false) {
        if !k || entry?.go != e.go { missing = 0 }
        keeps = k
        entry = e
        sub.adjustsFontSizeToFitWidth = k
        sub.minimumScaleFactor = 0.7
        veil.isHidden = !k
        setNeedsUpdateProperties()
        land()
        let n = switch e.look { case .mosaic: e.covers.count < 4 ? 1 : 4; case .stack: min(3, e.covers.count); case .blank: 0; default: 1 }
        while covers.count < max(1, n) { let c = CoverView(); covers.append(c) }
        for (i, c) in covers.enumerated() {
            guard i < n else { c.removeFromSuperview(); continue }
            box.insertSubview(c, at: 0)
            if let p = e.photo, e.look == .face { c.show(photo: p) } else { c.show(e.covers[i], sharp: false) }
            c.layer.cornerCurve = e.look == .face ? .circular : .continuous
            c.layer.cornerRadius = e.look == .mosaic && n == 4 ? 0 : coverCorner
            c.shade = e.look == .stack ? [0, 0.3, 0.5][i] : 0
        }
        let whole = e.look == .mosaic || e.look == .blank
        if e.look == .blank { box.addSubview(blank) } else if blankMade { blank.removeFromSuperview() }
        blankMade = e.look == .blank
        box.layer.cornerRadius = whole ? coverCorner : 0
        box.clipsToBounds = whole
        let hero = e.look == .hero, c = hero ? model.colours(e.covers[0]) : .plain
        wash.isHidden = !hero
        if hero { wash.image = UIImage(cgImage: WashPicture.of(e.covers[0], c)) }
        title.text = e.title
        sub.text = e.sub
        note.isHidden = !hero || e.paused == nil
        title.font = hero ? .round(22, .bold) : .round(14, .semibold)
        title.numberOfLines = hero ? 3 : Self.lines
        sub.font = .round(hero ? 16 : 13)
        title.textColor = hero ? UIColor(c.ink) : .white
        sub.textColor = hero ? UIColor(c.dim) : grey
        note.numberOfLines = Self.lines
        let left = e.from >= 1 ? clock(e.from) : nil
        if let t = e.paused {
            let s = NSMutableAttributedString(attachment: NSTextAttachment(image: UIImage(systemName: "pause.fill", withConfiguration: UIImage.SymbolConfiguration(font: .round(13)))!.withTintColor(sub.textColor, renderingMode: .alwaysOriginal)))
            s.append(NSAttributedString(string: "  " + [left, t].compactMap(\.self).joined(separator: " · ")))
            s.addAttributes([.font: sub.font!, .foregroundColor: sub.textColor!], range: NSRange(location: 0, length: s.length))
            note.attributedText = s
        }
        let spoken = e.paused.map { t in left.map { Say.pausedAtIn($0, t) } ?? Say.pausedIn(t) }
        accessibilityLabel = [e.title, e.sub, hero ? spoken ?? "" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let e = entry else { return }
        let w = contentView.bounds.width, h = contentView.bounds.height
        if e.look == .hero {
            wash.frame = contentView.bounds
            box.frame = CGRect(x: 16, y: (h - 112) / 2, width: 112, height: 112)
            covers[0].frame = box.bounds
            let x = box.frame.maxX + 16, tw = w - x - 16, line = Type.tall(21, 16), th = min(Type.tall(80, 22), title.sizeThatFits(CGSize(width: tw, height: 400)).height), nh = note.isHidden ? 0 : th > Type.tall(54, 22) ? line : min(line * 2, max(line, note.sizeThatFits(CGSize(width: tw, height: 400)).height)), all = th + 4 + line + nh
            title.textAlignment = .natural
            title.frame = CGRect(x: x, y: (h - all) / 2, width: tw, height: th)
            sub.frame = CGRect(x: x, y: title.frame.maxY + 4, width: tw, height: line)
            note.frame = CGRect(x: x, y: sub.frame.maxY, width: tw, height: nh)
            return
        }
        box.frame = CGRect(x: 0, y: 0, width: w, height: w)
        veil.frame = box.frame
        lower()
        switch e.look {
        case .mosaic where e.covers.count >= 4: for i in 0..<4 { covers[i].frame = CGRect(x: CGFloat(i % 2) * w / 2, y: CGFloat(i / 2) * w / 2, width: w / 2, height: w / 2) }
        case .blank:
            blank.frame = box.bounds
            let k = (w - 2) / 2
            for (i, q) in blank.subviews.enumerated() { q.frame = i == 4 ? blank.bounds : CGRect(x: CGFloat(i % 2) * (k + 2), y: CGFloat(i / 2) * (k + 2), width: k, height: k) }
        case .stack:
            for (i, c) in covers.prefix(e.covers.count).enumerated() {
                let k = 1 - 0.1 * CGFloat(i), s = w * 0.8 * k
                c.frame = CGRect(x: (w - s) / 2, y: w * (0.18 - 0.08 * CGFloat(i)) + (w * 0.8 - s) / 2 - w * 0.04 * CGFloat(i), width: s, height: s)
            }
        default: covers[0].frame = box.bounds
        }
        let small = w < 90
        title.isHidden = small
        sub.isHidden = small || e.look == .face && !keeps
        title.textAlignment = e.look == .face ? .center : .natural
        sub.textAlignment = title.textAlignment
        veil.layer.cornerRadius = e.look == .face ? w / 2 : coverCorner
        veil.layer.cornerCurve = e.look == .face ? .circular : .continuous
        if e.look == .face { covers[0].layer.cornerRadius = w / 2 }
        let th = Type.isLarge ? min(Type.tall(36, 14), title.sizeThatFits(CGSize(width: w, height: 400)).height) : Type.tall(18, 14)
        title.frame = CGRect(x: 0, y: w + 7, width: w, height: th)
        sub.frame = CGRect(x: 0, y: w + 7 + th, width: w, height: Type.tall(17, 13))
    }
}

final class HeadCell: UICollectionReusableView {
    static var high: CGFloat { 8 + Type.tall(44, 34) }
    static var under: CGFloat { 6 + Type.tall(21, 15) }
    let line = label(.round(15), grey)
    private let title = label(TitleFlight.big), count = Count(), back = UIButton.round("chevron.left", Say.back)
    private var buttons: [UIButton] = []
    var onBack: (() -> Void)?
    /// The letters are on their way here, above the pages.
    var away = false { didSet { for l in [title, count] { l.alpha = away ? 0 : 1 } } }

    func shown(_ n: Int?, in v: UIView) -> TitleFlight.Shown {
        layoutIfNeeded()
        func start(_ l: UILabel) -> CGPoint {
            let f = l.font!, px = 1 / max(1, traitCollection.displayScale), high = (f.lineHeight / px).rounded(.up) * px
            return l.convert(CGPoint(x: 0, y: ((l.bounds.height - high) / 2 / px).rounded() * px + (f.ascender / px).rounded() * px), to: v)
        }
        return .init(text: title.text ?? "", count: n, at: start(title), countAt: start(count), size: title.font.pointSize)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.accessibilityTraits = .header
        count.isAccessibilityElement = false
        count.font = TitleFlight.small
        count.textColor = grey
        back.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        for v in [title, count, back, line] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ t: String, _ n: Int?, _ b: [UIButton], deep: Bool) {
        title.text = t
        count.show(n)
        title.accessibilityValue = n?.formatted()
        swap(&buttons, b)
        back.isHidden = !deep
        setNeedsLayout()
    }
    func retitle(_ t: String) { title.text = t; setNeedsLayout() }
    func tell(_ n: Int?, _ b: [UIButton]) { count.show(n, moving: true); title.accessibilityValue = n?.formatted(); swap(&buttons, b) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let deep = !back.isHidden, x: CGFloat = deep ? 54 : 0, cw = count.intrinsicContentSize.width, right = CGFloat(buttons.count) * 52, room = bounds.width - x - cw - 10 - right, h = Type.tall(44, 34), y = 4 + (h - 44) / 2
        back.frame = CGRect(x: 0, y: y, width: 44, height: 44)
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: bounds.width - right + 8 + 52 * CGFloat(i), y: y, width: 44, height: 44) }
        let one = ((title.text ?? "") as NSString).size(withAttributes: [.font: TitleFlight.big]).width.rounded(.up), two = deep && one * 0.6 > room
        // A fraction to spare, or a smaller font can come out a hair too wide.
        let fit = min(1, max(0.6, (room - 2) / max(1, one)))
        title.font = two ? .round(19, .bold) : fit < 1 ? TitleFlight.big.withSize((TitleFlight.big.pointSize * fit).rounded(.down)) : TitleFlight.big
        title.numberOfLines = two ? 2 : 1
        let lines = two ? title.sizeThatFits(CGSize(width: room, height: 120)) : CGSize(width: one, height: h), high = max(h, lines.height.rounded(.up))
        title.frame = CGRect(x: x, y: 4 - (high - h) / 2, width: min(room, lines.width), height: high)
        count.frame = CGRect(x: title.frame.maxX + 10, y: y + 10, width: cw, height: 28)
        line.frame = CGRect(x: x, y: Self.high - 4, width: bounds.width - x, height: Self.under)
    }
}

final class NameCell: UICollectionReusableView {
    private let name = label(.round(22, .bold)), count = Count(), sign = UIImageView(), press = UIButton(type: .custom)
    private var buttons: [UIButton] = [], onOpen: (() -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        name.accessibilityTraits = .header
        count.isAccessibilityElement = false
        count.font = .digits(22, .bold)
        count.textColor = grey
        sign.tintColor = grey
        sign.contentMode = .center
        press.addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        press.addAction(UIAction { [weak self] _ in self?.dim(true) }, for: [.touchDown, .touchDragEnter])
        press.addAction(UIAction { [weak self] _ in self?.dim(false) }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        for v in [name, count, sign, press] { addSubview(v) }
    }
    private func dim(_ on: Bool) { UIView.animate(withDuration: 0.12) { for v in [self.name, self.sign] { v.alpha = on ? 0.5 : 1 } } }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ t: String, _ n: Int?, _ b: [UIButton], here: Bool = false, open: (() -> Void)? = nil) {
        name.text = t
        onOpen = open
        press.isHidden = open == nil
        press.accessibilityLabel = t
        press.accessibilityTraits = [.header, .button]
        press.accessibilityHint = Say.showsAllOfThem
        name.isAccessibilityElement = open == nil
        sign.image = here || open != nil ? UIImage(systemName: here ? "arrow.down.circle.fill" : "chevron.right", withConfiguration: UIImage.SymbolConfiguration(font: here ? .round(18, .semibold) : .round(15, .bold))) : nil
        count.show(n)
        name.accessibilityValue = n?.formatted()
        swap(&buttons, b)
        setNeedsLayout()
    }
    func tell(_ n: Int?, _ b: [UIButton]) { count.show(n, moving: true); name.accessibilityValue = n?.formatted(); swap(&buttons, b) }
    override func layoutSubviews() {
        super.layoutSubviews()
        name.frame = CGRect(x: 0, y: 0, width: min(bounds.width, name.intrinsicContentSize.width), height: bounds.height)
        count.frame = CGRect(x: name.frame.maxX + 7, y: 0, width: 120, height: bounds.height)
        press.frame = CGRect(x: -8, y: 0, width: name.frame.maxX + 44, height: bounds.height)
        sign.frame = CGRect(x: name.frame.maxX + 8, y: 0, width: sign.image?.size.width ?? 0, height: bounds.height)
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: bounds.width - 40 - 48 * CGFloat(buttons.count - 1 - i), y: (bounds.height - 40) / 2, width: 40, height: 40) }
    }
}

private extension UICollectionReusableView {
    /// The page owns these buttons, so one with an open menu is left alone.
    func swap(_ l: inout [UIButton], _ new: [UIButton]) {
        for b in l where !new.contains(b) && b.superview === self { b.removeFromSuperview() }
        for b in new where b.superview !== self { addSubview(b) }
        l = new
        setNeedsLayout()
    }
}
