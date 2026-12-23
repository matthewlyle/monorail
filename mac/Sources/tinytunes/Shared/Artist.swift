import CoreGraphics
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
    var hasPicture: Bool { art != nil || back != nil || photo != nil }

    func facts(records n: Int) -> String {
        [from, kind, "\(n.formatted()) album\(n == 1 ? "" : "s")"].filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
}

/// The picture at the top of an artist's page.
struct Backdrop {
    /// A picture is whole, in the middle. Without one there are only colours.
    enum Kind { case picture, wash }
    let kind: Kind, image: CGImage
    /// What carries on at both sides of a picture, three times as wide.
    var sides: CGImage? = nil
}

extension ArtStore {
    func picture(_ path: String, _ width: Int, _ height: Int) async -> CGImage? {
        guard let f: String = try? await engine.call("picture", ["path": path, "width": width, "height": height]) else { return nil }
        return await Self.decode(f)
    }

    /// The best there is: a background, or their photo, or the newest cover's colours.
    func backdrop(_ a: Artist, newest: Album?, _ colours: Colours) async -> Backdrop? {
        func whole(_ i: CGImage?) async -> Backdrop? {
            guard let i else { return nil }
            return Backdrop(kind: .picture, image: i, sides: await Blurred.sides(i))
        }
        if let p = a.art, let b = await scene(p, { await whole(self.picture(p, 2000, 1125)) }) { return b }
        if let f = a.back, let b = await scene(f, { await whole(Self.decode(f)) }) { return b }
        if let p = a.photo, let b = await scene(p, { await whole(self.picture(p, 1200, 1200).map(Self.squared)) }) { return b }
        return newest.map { Backdrop(kind: .wash, image: WashPicture.of($0, colours)) }
    }

    /// A tall photo keeps the square nearer its top, where the face is.
    private static func squared(_ i: CGImage) -> CGImage {
        guard i.height > i.width else { return i }
        return i.cropping(to: CGRect(x: 0, y: (i.height - i.width) / 5, width: i.width, height: i.width)) ?? i
    }

    /// The same, when it's already here.
    func ready(_ a: Artist) -> Backdrop? { [a.art, a.back, a.photo].compactMap(\.self).first.flatMap { scene($0) } }
}
