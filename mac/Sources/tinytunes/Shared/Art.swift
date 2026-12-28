import ImageIO
import Foundation

final class ArtStore {
    static let small = 320, large = 800
    let engine: Engine
    private let cache = NSCache<NSString, CGImage>()
    private var turn = 0
    private let scenes = NSCache<NSString, Kept>()
    private var making: [String: Task<Backdrop?, Never>] = [:]
    private final class Kept { let it: Backdrop; init(_ b: Backdrop) { it = b } }

    init(engine: Engine) {
        self.engine = engine
        cache.totalCostLimit = 160 << 20
        scenes.totalCostLimit = 60 << 20
    }

    /// Another library has other covers under the same numbers.
    func clear() {
        turn += 1
        cache.removeAllObjects()
        scenes.removeAllObjects()
        making = [:]
        WashPicture.clear()
    }

    /// Pictures from a library that isn't open yet, for after `clear`.
    struct Early { let id: String, isPhoto: Bool, image: CGImage }
    func keep(_ l: [Early]) { for e in l { cache.setObject(e.image, forKey: (e.isPhoto ? e.id : "\(e.id)-\(Self.small)") as NSString, cost: e.image.bytesPerRow * e.image.height) } }

    func ready(_ album: Album, _ size: Int) -> CGImage? { album.id == Liked.id ? Liked.picture : cache.object(forKey: "\(album.id)-\(size)" as NSString) }

    func load(_ album: Album, _ size: Int) async -> CGImage? {
        if let i = ready(album, size) { return i }
        let mine = turn
        guard album.thumb != nil, let path: String = try? await engine.call("cover", ["album": album.id, "size": size]),
              let i = await Self.decode(path), mine == turn else { return nil }
        cache.setObject(i, forKey: "\(album.id)-\(size)" as NSString, cost: i.bytesPerRow * i.height)
        return i
    }

    func ready(photo: String) -> CGImage? { cache.object(forKey: photo as NSString) }

    func load(photo: String) async -> CGImage? {
        if let i = ready(photo: photo) { return i }
        let mine = turn
        guard let i = await picture(photo, Self.small, Self.small), mine == turn else { return nil }
        cache.setObject(i, forKey: photo as NSString, cost: i.bytesPerRow * i.height)
        return i
    }

    func scene(_ key: String) -> Backdrop? { scenes.object(forKey: key as NSString)?.it }

    /// Two askers for the same picture share one.
    func scene(_ key: String, _ make: @escaping () async -> Backdrop?) async -> Backdrop? {
        if let b = scene(key) { return b }
        if let t = making[key] { return await t.value }
        let mine = turn, t = Task { await make() }
        making[key] = t
        let b = await t.value
        guard mine == turn else { return nil }
        making[key] = nil
        if let b { scenes.setObject(Kept(b), forKey: key as NSString, cost: b.image.bytesPerRow * b.image.height) }
        return b
    }

    /// A logo, with its see-through parts. It's small, so it's ready before the page appears.
    static func clear(_ path: String) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    @concurrent static func decode(_ path: String) async -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return nil }
        guard let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        // Redrawn in the screen's own pixel layout and colours, or macOS converts it on the main thread as it appears and scrolling stutters.
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: Device.colours.withLock { $0 },
                                bitmapInfo: Pixels.solid.rawValue) else { return i }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return c.makeImage()
    }
}
