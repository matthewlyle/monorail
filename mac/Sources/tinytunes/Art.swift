import ImageIO
import SwiftUI

/// Covers, decoded off the main thread and kept while there's room.
final class ArtStore {
    static let small = 320, large = 800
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

/// A cover. Until it loads, its own main colour holds the space.
struct Cover: View {
    let album: Album
    var large = false
    @Environment(Model.self) private var model
    @State private var image: CGImage?
    @State private var sharp: CGImage?

    var body: some View {
        let small = image ?? model.art.ready(album, ArtStore.small)
        Rectangle().fill(model.colours(album).key)
            .overlay {
                if album.thumb == nil {
                    Text(album.title).font(.system(size: 14, design: .rounded)).foregroundStyle(Color(white: 0.67)).multilineTextAlignment(.center).padding(12)
                }
                if let small { Image(decorative: small, scale: 2).resizable().scaledToFill().transition(.opacity) }
                if let sharp { Image(decorative: sharp, scale: 2).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: album.id) {
                if model.art.ready(album, ArtStore.small) == nil {
                    let i = await model.art.load(album, ArtStore.small)
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.18)) { image = i } }
                }
                if large {
                    // The sharp copy arrives after the cover has finished growing, so decoding never shares its frames.
                    let i = await model.art.load(album, ArtStore.large)
                    if !Task.isCancelled { sharp = i }
                }
            }
    }
}
