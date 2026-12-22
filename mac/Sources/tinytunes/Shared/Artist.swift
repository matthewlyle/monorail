import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// What an artist's page says and shows.
nonisolated struct Artist: Decodable, Sendable {
    struct Near: Decodable, Sendable { let name: String, photo: String? }
    let name: String, bio: String, kind: String, from: String
    let similar: [Near]
    /// The songs you've played most.
    let top: [Track]
    /// Files on this device.
    let logo: String?, back: String?
    /// The server's pictures.
    let photo: String?, art: String?
    /// False until the server and TheAudioDB have been asked about them.
    let known: Bool

    func facts(records n: Int) -> String {
        [from, kind, "\(n.formatted()) album\(n == 1 ? "" : "s")"].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
}

/// The picture at the top of an artist's page.
struct Backdrop {
    /// A wide picture fills the top. A photo sits at the right, twice as wide as it's tall.
    enum Kind { case wide, side, wash }
    let kind: Kind, image: CGImage
}

extension ArtStore {
    func picture(_ path: String, _ width: Int, _ height: Int) async -> CGImage? {
        guard let f: String = try? await engine.call("picture", ["path": path, "width": width, "height": height]) else { return nil }
        return await Self.decode(f)
    }

    /// The best there is: a background, or their photo, or the newest cover's colours.
    func backdrop(_ a: Artist, newest: Album?, _ colours: Colours) async -> Backdrop? {
        if let p = a.art, let i = await picture(p, 2000, 1125) { return Backdrop(kind: .wide, image: i) }
        if let f = a.back, let i = await Self.decode(f) { return Backdrop(kind: .wide, image: i) }
        if let p = a.photo, let i = await picture(p, 1200, 1200), let w = await Portrait.wide(i) { return Backdrop(kind: .side, image: w) }
        return newest.map { Backdrop(kind: .wash, image: WashPicture.of($0, colours)) }
    }
}

/// Makes a square photo wide enough for the top of a page. It melts into a soft mirror of itself, which fades to black.
nonisolated enum Portrait {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    @concurrent static func wide(_ photo: CGImage) async -> CGImage? {
        let w = CGFloat(photo.width), h = CGFloat(photo.height), s = min(w, h), all = CGRect(x: 0, y: 0, width: 2 * s, height: s)
        // Core Image counts from the bottom. A tall photo keeps the part nearer its top.
        let cut = CIImage(cgImage: photo).cropped(to: CGRect(x: (w - s) / 2, y: (h - s) * 0.8, width: s, height: s)).transformed(by: .init(translationX: -(w - s) / 2, y: -(h - s) * 0.8))
        let right = cut.transformed(by: .init(translationX: s, y: 0)), left = cut.transformed(by: .init(scaleX: -1, y: 1).concatenating(.init(translationX: s, y: 0)))
        let soft = right.composited(over: left).clampedToExtent().applyingGaussianBlur(sigma: s * 0.07).cropped(to: all)
        func across(_ from: CGFloat, _ to: CGFloat) -> CIImage {
            let g = CIFilter.smoothLinearGradient()
            g.point0 = CGPoint(x: from * s, y: 0)
            g.point1 = CGPoint(x: to * s, y: 0)
            g.color0 = .black
            g.color1 = .white
            return g.outputImage!.cropped(to: all)
        }
        func blend(_ top: CIImage, _ under: CIImage, _ mask: CIImage) -> CIImage {
            top.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: under, kCIInputMaskImageKey: mask])
        }
        let out = blend(blend(right, soft, across(1, 1.62)), CIImage(color: .black).cropped(to: all), across(0, 1.1))
        return context.createCGImage(out, from: all, format: .BGRA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }
}
