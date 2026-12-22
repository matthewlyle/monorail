import UIKit

/// One record, playlist, collection or artist on a page.
final class TileCell: UICollectionViewCell {
    private var covers: [CoverView] = []
    private let box = UIView(), title = label(.round(14, .semibold)), sub = label(.round(13), grey), note = label(.round(16))
    private let wash = UIImageView()
    private(set) var entry: Entry?
    /// Nil until it's known, so a tile that has just come into view doesn't move.
    private var dimmed: Bool?

    override init(frame: CGRect) {
        super.init(frame: frame)
        wash.layer.cornerRadius = 16
        wash.layer.cornerCurve = .continuous
        wash.clipsToBounds = true
        for v in [wash, box, title, sub, note] { contentView.addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError() }

    /// What Room grows out of.
    var source: UIView { entry?.look == .hero || entry?.look == .cover ? covers[0] : box }

    func show(_ e: Entry) {
        entry = e
        let n = switch e.look { case .mosaic: e.covers.count < 4 ? 1 : 4; case .stack: min(3, e.covers.count); default: 1 }
        while covers.count < n { let c = CoverView(); covers.append(c) }
        for (i, c) in covers.enumerated() {
            guard i < n else { c.removeFromSuperview(); continue }
            // The first cover is in front.
            box.insertSubview(c, at: 0)
            c.show(e.covers[i], sharp: false)
            c.layer.cornerRadius = e.look == .mosaic && n == 4 ? 0 : coverCorner
            c.shade = e.look == .stack ? [0, 0.3, 0.5][i] : 0
        }
        box.layer.cornerRadius = e.look == .mosaic ? coverCorner : 0
        box.clipsToBounds = e.look == .mosaic
        let hero = e.look == .hero, c = model.colours(e.covers[0])
        wash.isHidden = !hero
        if hero { wash.image = UIImage(cgImage: WashPicture.of(e.covers[0], c)) }
        title.text = e.title
        sub.text = e.sub
        note.text = e.note
        note.isHidden = !hero || e.note.isEmpty
        title.font = hero ? .round(22, .bold) : .round(14, .semibold)
        title.numberOfLines = hero ? 3 : 1
        sub.font = .round(hero ? 16 : 13)
        title.textColor = hero ? UIColor(c.ink) : .white
        sub.textColor = hero ? UIColor(c.dim) : grey
        note.textColor = sub.textColor
        accessibilityLabel = [e.title, e.sub, hero ? e.note : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        dimmed = nil
        setNeedsUpdateProperties()
        setNeedsLayout()
    }

    override func updateProperties() {
        super.updateProperties()
        guard let e = entry else { return }
        let on = !model.can(e.go)
        guard on != dimmed else { return }
        contentView.dim(on, [wash, box, title, sub, note], covers: covers, moving: dimmed != nil)
        dimmed = on
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let e = entry else { return }
        let w = contentView.bounds.width, h = contentView.bounds.height
        if e.look == .hero {
            wash.frame = contentView.bounds
            box.frame = CGRect(x: 16, y: 16, width: h - 32, height: h - 32)
            covers[0].frame = box.bounds
            let x = box.frame.maxX + 16, tw = w - x - 16, th = min(80, title.sizeThatFits(CGSize(width: tw, height: 200)).height), all = th + 4 + 21 + (note.isHidden ? 0 : 21)
            title.frame = CGRect(x: x, y: (h - all) / 2, width: tw, height: th)
            sub.frame = CGRect(x: x, y: title.frame.maxY + 4, width: tw, height: 21)
            note.frame = CGRect(x: x, y: sub.frame.maxY, width: tw, height: 21)
            return
        }
        box.frame = CGRect(x: 0, y: 0, width: w, height: w)
        switch e.look {
        case .mosaic where e.covers.count >= 4: for i in 0..<4 { covers[i].frame = CGRect(x: CGFloat(i % 2) * w / 2, y: CGFloat(i / 2) * w / 2, width: w / 2, height: w / 2) }
        case .stack:
            for (i, c) in covers.prefix(e.covers.count).enumerated() {
                let k = 1 - 0.1 * CGFloat(i), s = w * 0.8 * k
                c.frame = CGRect(x: (w - s) / 2, y: w * (0.18 - 0.08 * CGFloat(i)) + (w * 0.8 - s) / 2 - w * 0.04 * CGFloat(i), width: s, height: s)
            }
        default: covers[0].frame = box.bounds
        }
        let small = w < 90
        title.isHidden = small
        sub.isHidden = small
        title.frame = CGRect(x: 0, y: w + 7, width: w, height: 18)
        sub.frame = CGRect(x: 0, y: w + 25, width: w, height: 17)
    }
}

/// A page's name, how much is on it, and its round buttons.
final class HeadCell: UICollectionReusableView {
    private let title = label(TitleFlight.big), count = Count(), back = UIButton.round("chevron.left", "Back"), play = UIButton.round("play.fill", "Play")
    private var buttons: [UIButton] = []
    var onBack: (() -> Void)?, onPlay: (() -> Void)?
    /// The letters are on their way here, above the pages.
    var away = false { didSet { for l in [title, count] { l.alpha = away ? 0 : 1 } } }

    /// Its words, and where they start in another view.
    func shown(_ n: Int?, in v: UIView) -> TitleFlight.Shown {
        layoutIfNeeded()
        func start(_ l: UILabel) -> CGPoint {
            let f = l.font!, px = 1 / max(1, traitCollection.displayScale), high = (f.lineHeight / px).rounded(.up) * px
            return l.convert(CGPoint(x: 0, y: ((l.bounds.height - high) / 2 / px).rounded() * px + (f.ascender / px).rounded() * px), to: v)
        }
        return .init(text: title.text ?? "", count: n, at: start(title), countAt: start(count))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.6
        title.accessibilityTraits = .header
        count.font = TitleFlight.small
        count.textColor = grey
        back.addAction(UIAction { [weak self] _ in self?.onBack?() }, for: .touchUpInside)
        play.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .touchUpInside)
        for v in [title, count, back, play] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ t: String, _ n: Int?, _ b: [UIButton], deep: Bool) {
        title.text = t
        count.show(n)
        swap(&buttons, b)
        back.isHidden = !deep
        play.isHidden = !deep
        setNeedsLayout()
    }
    func tell(_ n: Int?, _ b: [UIButton]) { count.show(n, moving: true); swap(&buttons, b) }

    override func layoutSubviews() {
        super.layoutSubviews()
        let deep = !back.isHidden, x: CGFloat = deep ? 54 : 0, cw = count.intrinsicContentSize.width, right = CGFloat(buttons.count + (deep ? 1 : 0)) * 52, room = bounds.width - x - cw - 10 - right
        back.frame = CGRect(x: 0, y: 4, width: 44, height: 44)
        play.frame = CGRect(x: bounds.width - 44, y: 4, width: 44, height: 44)
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: bounds.width - right + 8 + 52 * CGFloat(i), y: 4, width: 44, height: 44) }
        // A long name goes on two lines before it gets too small.
        let one = ((title.text ?? "") as NSString).size(withAttributes: [.font: TitleFlight.big]).width.rounded(.up), two = deep && one * 0.6 > room
        title.font = two ? .round(19, .bold) : TitleFlight.big
        title.numberOfLines = two ? 2 : 1
        title.frame = CGRect(x: x, y: 4, width: two ? min(room, title.sizeThatFits(CGSize(width: room, height: 60)).width) : min(room, one), height: 44)
        count.frame = CGRect(x: title.frame.maxX + 10, y: 14, width: cw, height: 28)
    }
}

final class NameCell: UICollectionReusableView {
    private let name = label(.round(22, .bold)), count = Count()
    private var buttons: [UIButton] = []
    override init(frame: CGRect) {
        super.init(frame: frame)
        name.accessibilityTraits = .header
        count.font = .digits(22, .bold)
        count.textColor = grey
        for v in [name, count] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ t: String, _ n: Int?, _ b: [UIButton]) {
        name.text = t
        count.show(n)
        swap(&buttons, b)
        setNeedsLayout()
    }
    func tell(_ n: Int?, _ b: [UIButton]) { count.show(n, moving: true); swap(&buttons, b) }
    override func layoutSubviews() {
        super.layoutSubviews()
        name.frame = CGRect(x: 0, y: 0, width: min(bounds.width, name.intrinsicContentSize.width), height: bounds.height)
        count.frame = CGRect(x: name.frame.maxX + 7, y: 0, width: 80, height: bounds.height)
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
