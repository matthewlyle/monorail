import AppKit
import SwiftUI

func rounded(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
}

func words(_ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor) -> CATextLayer {
    let t = CATextLayer()
    t.font = rounded(size, weight)
    t.fontSize = size
    t.foregroundColor = colour.cgColor
    t.truncationMode = .end
    t.contentsScale = 2
    t.actions = ["contents": NSNull(), "string": NSNull()]
    return t
}

/// Every cover's corners, whatever its size.
let coverCorner: CGFloat = 6

/// A cover. Until it loads, its own main colour holds the space. With no cover, the title does.
final class CoverBox {
    let layer = CALayer()
    private(set) var album: Album?
    private var photo: String?
    private var task: Task<Void, Never>?
    private lazy var title: CATextLayer = {
        let t = words(14, .regular, NSColor(white: 0.67, alpha: 1))
        t.isWrapped = true
        t.alignmentMode = .center
        layer.addSublayer(t)
        return t
    }()

    init() {
        layer.masksToBounds = true
        layer.contentsGravity = .resizeAspectFill
        layer.minificationFilter = .trilinear
        layer.actions = ["contents": NSNull(), "backgroundColor": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
    }

    var frame: CGRect {
        get { layer.frame }
        set {
            layer.frame = newValue
            if album?.thumb == nil, album != nil { title.frame = CGRect(x: 12, y: newValue.height / 2 - 30, width: max(0, newValue.width - 24), height: 60) }
        }
    }

    func show(_ a: Album, _ model: Model, sharp: Bool = false) {
        layer.backgroundColor = NSColor(model.colours(a).key).cgColor
        guard album != a || photo != nil else { return }
        task?.cancel()
        photo = nil
        album = a
        layer.contents = sharp ? model.art.ready(a, ArtStore.large) ?? model.art.ready(a, ArtStore.small) : model.art.ready(a, ArtStore.small)
        if a.thumb == nil {
            title.string = a.title
            title.isHidden = false
            frame = layer.frame
        } else if title.superlayer != nil { title.isHidden = true }
        guard a.thumb != nil, layer.contents == nil || sharp else { return }
        task = Task { [weak self] in
            if self?.layer.contents == nil, let i = await model.art.load(a, ArtStore.small), !Task.isCancelled {
                self?.layer.contents = i
                let f = CABasicAnimation(keyPath: "contents")
                f.duration = 0.18
                self?.layer.add(f, forKey: "contents")
            }
            if sharp, let i = await model.art.load(a, ArtStore.large), !Task.isCancelled { self?.layer.contents = i }
        }
    }

    func show(photo p: String, _ model: Model) {
        guard photo != p else { return }
        task?.cancel()
        (album, photo) = (nil, p)
        if title.superlayer != nil { title.isHidden = true }
        layer.backgroundColor = CGColor(gray: 0.17, alpha: 1)
        layer.contents = model.art.ready(photo: p)
        guard layer.contents == nil else { return }
        task = Task { [weak self] in
            guard let i = await model.art.load(photo: p), !Task.isCancelled else { return }
            self?.layer.contents = i
            let f = CABasicAnimation(keyPath: "contents")
            f.duration = 0.18
            self?.layer.add(f, forKey: "contents")
        }
    }
}
