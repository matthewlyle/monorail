import Accelerate
import AppKit
import SwiftUI

/// Slows every movement down for checking. 1 in normal use.
nonisolated let slow = Double(ProcessInfo.processInfo.environment["TINYTUNES_SLOW"] ?? "") ?? 1

func quietly(_ f: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    f()
    CATransaction.commit()
}

/// How long going from one page or record to another takes.
nonisolated let pace = 0.3

/// A spring whose place and speed are known at any moment, so it can turn around without a jump.
struct Motion {
    var from: CGFloat = 0, to: CGFloat = 0, speed: CGFloat = 0, start: CFTimeInterval = 0, time = 0.42, bounce = 0.0

    func value(_ now: CFTimeInterval) -> (at: CGFloat, speed: CGFloat) {
        let w = 2 * .pi / (time * slow), t = max(0, now - start), a = from - to
        if bounce > 0 {
            let z = 1 - bounce, k = w * sqrt(1 - z * z), b = (speed + z * w * a) / k, e = exp(-z * w * t), c = cos(k * t), s = sin(k * t)
            return (to + e * (a * c + b * s), e * ((b * k - z * w * a) * c - (a * k + z * w * b) * s))
        }
        let b = speed + w * a, e = exp(-w * t)
        return (to + (a + b * t) * e, (b - w * (a + b * t)) * e)
    }
}

extension CALayer {
    func fade(from: Float, to: Float, _ time: Double, after: Double = 0) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = time * slow
        a.beginTime = after > 0 ? CACurrentMediaTime() + after * slow : 0
        a.fillMode = .backwards
        opacity = to
        add(a, forKey: "opacity")
    }

    /// Moves a value on the spring. macOS draws these frames itself, so a busy app can't make them stutter.
    func spring(_ key: String, _ from: Any, _ to: Any, time: Double, velocity: CGFloat = 0, bounce: Double = 0, after: Double = 0) {
        let a = CASpringAnimation(perceptualDuration: time * slow, bounce: bounce)
        a.keyPath = key
        a.initialVelocity = velocity
        a.duration = a.settlingDuration
        a.fromValue = from
        a.toValue = to
        a.beginTime = after > 0 ? CACurrentMediaTime() + after * slow : 0
        a.fillMode = .backwards
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        add(a, forKey: key)
        setValue(to, forKeyPath: key)
    }
}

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

/// A cover. Until it loads, its own main colour holds the space. With no cover, the title does.
/// Every cover's corners, whatever its size.
let coverCorner: CGFloat = 6

final class CoverBox {
    let layer = CALayer()
    private(set) var album: Album?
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
        guard album != a else { return }
        task?.cancel()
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
}

/// Draws a record's 6 by 6 colours as one small picture for macOS to stretch. Blending in Oklab keeps the middles from going grey.
enum WashPicture {
    private static var kept: [String: CGImage] = [:]

    static func of(_ a: Album?, _ c: Colours) -> CGImage {
        if let a, let i = kept[a.id + c.tone] { return i }
        let i = draw(c.wash.map { NSColor($0).usingColorSpace(.sRGB)! }.map { lab($0.redComponent, $0.greenComponent, $0.blueComponent) })
        if kept.count > 60 { kept = [:] }
        if let a { kept[a.id + c.tone] = i }
        return i
    }

    private static func lab(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Float> {
        func l(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (l(r), l(g), l(b))
        let x = cbrt(0.41222147 * r + 0.53633254 * g + 0.05144599 * b), y = cbrt(0.2119035 * r + 0.6806995 * g + 0.10739696 * b), z = cbrt(0.08830246 * r + 0.28171884 * g + 0.6299787 * b)
        return SIMD3(Float(0.21045426 * x + 0.7936178 * y - 0.00407205 * z), Float(1.9779985 * x - 2.4285922 * y + 0.4505937 * z), Float(0.02590404 * x + 0.78277177 * y - 0.80867577 * z))
    }

    private static func draw(_ g: [SIMD3<Float>]) -> CGImage {
        let n = 160
        // Weights for a smooth curve through the grid, the same across and down.
        let w: [[(Int, Float)]] = (0..<n).map { i in
            let x = Float(i) / Float(n - 1) * 5, k = min(4, Int(x)), t = x - Float(k), t2 = t * t, t3 = t2 * t
            return [(max(0, k - 1), (1 - 3 * t + 3 * t2 - t3) / 6), (k, (4 - 6 * t2 + 3 * t3) / 6), (k + 1, (1 + 3 * t + 3 * t2 - 3 * t3) / 6), (min(5, k + 2), t3 / 6)]
        }
        var out = [UInt8](repeating: 255, count: n * n * 4), seed: UInt32 = 7
        func put(_ v: Float) -> UInt8 {
            let c = max(0, min(1, v)), e = c <= 0.0031308 ? 12.92 * c : 1.055 * powf(c, 1 / 2.4) - 0.055
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(max(0, min(255, e * 255 + Float(seed >> 24) / 256)))
        }
        for y in 0..<n {
            var row = [SIMD3<Float>](repeating: .zero, count: 6)
            for x in 0..<6 { for (k, v) in w[y] { row[x] += g[k * 6 + x] * v } }
            for x in 0..<n {
                var c = SIMD3<Float>.zero
                for (k, v) in w[x] { c += row[k] * v }
                let a = c.x + 0.39633778 * c.y + 0.21580376 * c.z, b = c.x - 0.10556135 * c.y - 0.06385417 * c.z, d = c.x - 0.08948418 * c.y - 1.2914855 * c.z
                let (l, m, s) = (a * a * a, b * b * b, d * d * d), o = (y * n + x) * 4
                out[o] = put(4.0767417 * l - 3.3077116 * m + 0.23096993 * s)
                out[o + 1] = put(-1.268438 * l + 2.6097574 * m - 0.3413194 * s)
                out[o + 2] = put(-0.00419609 * l - 0.7034186 * m + 1.7076147 * s)
            }
        }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data(out) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
}

/// Small pictures of a cover, from sharp to very soft.
enum Blurred {
    /// Rows of words, each soft and then softer. Drawn at half size, because blur hides the rest, and blurred on every core at once.
    static func words(_ rows: [CALayer]) -> [[CGImage]] {
        nonisolated struct Sheet: @unchecked Sendable { let c: CGContext, data: UnsafeMutableRawPointer, w: Int, h: Int }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let sheets: [Sheet] = rows.compactMap { l in
            let w = Int(l.bounds.width / 2), h = Int(l.bounds.height / 2) + pad
            guard w > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return nil }
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 0.5, y: -0.5)
            for s in l.sublayers ?? [] where !s.isHidden {
                c.saveGState()
                c.translateBy(x: s.frame.minX, y: s.frame.minY + CGFloat(pad))
                s.render(in: c)
                c.restoreGState()
            }
            return Sheet(c: c, data: data, w: w, h: h)
        }
        guard sheets.count == rows.count else { return rows.map { _ in [] } }
        nonisolated final class Out: @unchecked Sendable { var images: [[CGImage]]; init(_ n: Int) { images = Array(repeating: [], count: n) } }
        let out = Out(sheets.count), lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: sheets.count) { n in
            let s = sheets[n], row = s.w * 4, next = UnsafeMutableRawPointer.allocate(byteCount: s.h * row, alignment: 16)
            defer { next.deallocate() }
            var made: [CGImage] = []
            for size: UInt32 in [3, 7] {
                var from = vImage_Buffer(data: s.data, height: UInt(s.h), width: UInt(s.w), rowBytes: row), to = vImage_Buffer(data: next, height: UInt(s.h), width: UInt(s.w), rowBytes: row)
                vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend))
                s.data.copyMemory(from: next, byteCount: s.h * row)
                if let i = s.c.makeImage() { made.append(i) }
            }
            lock.withLock { out.images[n] = made }
        }
        return out.images
    }
    /// Room for the blur above and below the words.
    static let pad = 8

    static func steps(_ contents: Any?) -> [CGImage] {
        guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return [] }
        let i = contents as! CGImage, n = 96, row = n * 4, k = CGFloat(n) / CGFloat(min(i.width, i.height)), w = CGFloat(i.width) * k, h = CGFloat(i.height) * k
        guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return [] }
        c.interpolationQuality = .medium
        c.draw(i, in: CGRect(x: (CGFloat(n) - w) / 2, y: (CGFloat(n) - h) / 2, width: w, height: h))
        var out = [c.makeImage()].compactMap(\.self), next = [UInt8](repeating: 0, count: n * row)
        for size: UInt32 in [9, 19, 39] {
            next.withUnsafeMutableBytes { p in
                var from = vImage_Buffer(data: data, height: UInt(n), width: UInt(n), rowBytes: row), to = vImage_Buffer(data: p.baseAddress!, height: UInt(n), width: UInt(n), rowBytes: row)
                vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend))
                data.copyMemory(from: p.baseAddress!, byteCount: n * row)
            }
            if let i = c.makeImage() { out.append(i) }
        }
        return out
    }
}
