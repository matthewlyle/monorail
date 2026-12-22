import ImageIO
import Foundation

/// Covers, decoded off the main thread and kept while there's room.
final class ArtStore {
    #if os(iOS)
    /// Room's cover is as wide as the screen, about 1,200 pixels.
    static let small = 320, large = 1200
    #else
    static let small = 320, large = 800
    #endif
    private let engine: Engine
    private let cache = NSCache<NSString, CGImage>()

    init(engine: Engine) {
        self.engine = engine
        cache.totalCostLimit = 160 << 20
    }

    func ready(_ album: Album, _ size: Int) -> CGImage? { cache.object(forKey: "\(album.id)-\(size)" as NSString) }

    func load(_ album: Album, _ size: Int) async -> CGImage? {
        if let i = ready(album, size) { return i }
        guard album.thumb != nil, let path: String = try? await engine.call("cover", ["album": album.id, "size": size]),
              let i = await Self.decode(path) else { return nil }
        cache.setObject(i, forKey: "\(album.id)-\(size)" as NSString, cost: i.bytesPerRow * i.height)
        return i
    }

    @concurrent private static func decode(_ path: String) async -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil) else { return nil }
        guard let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
        // Redrawn in the screen's own pixel layout, or macOS converts it on the main thread as it appears and scrolling stutters.
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return i }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return c.makeImage()
    }
}
