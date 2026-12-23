import SwiftUI

/// Liked Songs, a playlist the engine makes from the songs you like.
nonisolated enum Liked {
    static let id = "liked"
    /// Its picture goes everywhere a cover does.
    static let cover = Album(id: id, title: "Liked Songs", artist: "", year: nil, added: 0, played: nil, thumb: id, tracks: 0, letter: "", genres: [], lossless: true)

    /// A heart in the icon's speaker.
    static let picture: CGImage = {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, n = 800
        let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        func rgb(_ x: Int) -> CGColor { CGColor(srgbRed: CGFloat(x >> 16) / 255, green: CGFloat(x >> 8 & 255) / 255, blue: CGFloat(x & 255) / 255, alpha: 1) }
        func blend(_ l: [Int], _ at: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: space, colors: l.map(rgb) as CFArray, locations: at)! }
        func circle(_ r: CGFloat) -> CGRect { CGRect(x: 50 - r, y: 50 - r, width: 2 * r, height: 2 * r) }
        // A hundred across, from the top.
        c.translateBy(x: 0, y: CGFloat(n))
        c.scaleBy(x: CGFloat(n) / 100, y: -CGFloat(n) / 100)
        let all: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        c.drawLinearGradient(blend([0x3a1145, 0xa02a5e, 0xf0705f], [0, 0.5, 1]), start: CGPoint(x: 16, y: -7), end: CGPoint(x: 84, y: 107), options: all)
        c.setFillColor(rgb(0x120616))
        c.fillEllipse(in: circle(35))
        c.saveGState()
        c.addEllipse(in: circle(30))
        c.clip()
        c.drawRadialGradient(blend([0x120616, 0x2b1430, 0x5a3558], [0, 0.45, 1]), startCenter: CGPoint(x: 50, y: 50), startRadius: 0, endCenter: CGPoint(x: 50, y: 50), endRadius: 33, options: all)
        c.restoreGState()
        let h = CGMutablePath()
        h.move(to: CGPoint(x: 50, y: 66.5))
        for (x1, y1, x2, y2, x, y) in [(43, 61, 33.5, 54.5, 33.5, 45.8), (33.5, 40.3, 37.6, 36.5, 42.3, 36.5), (45.6, 36.5, 48.5, 38.3, 50, 41.3), (51.5, 38.3, 54.4, 36.5, 57.7, 36.5), (62.4, 36.5, 66.5, 40.3, 66.5, 45.8), (66.5, 54.5, 57, 61, 50, 66.5)] as [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] {
            h.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        h.closeSubpath()
        c.addPath(h.copy(strokingWithWidth: 2, lineCap: .round, lineJoin: .round, miterLimit: 1).union(h))
        c.clip()
        c.drawRadialGradient(blend([0xffe9df, 0xff9d85], [0, 1]), startCenter: CGPoint(x: 46, y: 45.5), startRadius: 0, endCenter: CGPoint(x: 46, y: 45.5), endRadius: 26, options: all)
        return c.makeImage()!
    }()

    /// Today, Yesterday or Dec 21, with the year when it's another one.
    static func day(_ t: Int, now: Date = .now) -> String {
        guard t > 0 else { return "" }
        let d = Date(timeIntervalSince1970: Double(t)), c = Calendar.current
        if c.isDate(d, inSameDayAs: now) { return "Today" }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "Yesterday" }
        let f = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return d.formatted(c.isDate(d, equalTo: now, toGranularity: .year) ? f : f.year())
    }
}

extension Record { var isLiked: Bool { kind == .playlist && id == Liked.id } }

/// A song you just liked or stopped liking, so its heart can beat.
struct Beat: Equatable { let track: String, on: Bool, n: Int }

/// A song's heart. It fills and beats twice, like the speaker in the icon.
struct Heart: View {
    let music: Music, track: Track, size: CGFloat, calm: Bool
    @State private var beats = 0

    private struct Pulse { var scale = 1.0, ring = 0.5, glow = 0.0 }

    var body: some View {
        let on = music.isLiked(track)
        ZStack {
            Image(systemName: "heart").opacity(on ? 0 : 1)
            Image(systemName: "heart.fill").opacity(on ? 1 : 0)
                .keyframeAnimator(initialValue: Pulse(), trigger: beats) { v, p in
                    v.scaleEffect(p.scale).background { Circle().strokeBorder(lineWidth: 2).frame(width: size * 1.7, height: size * 1.7).scaleEffect(p.ring).opacity(p.glow) }
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        MoveKeyframe(0.3)
                        CubicKeyframe(1.32, duration: 0.16 * slow)
                        CubicKeyframe(0.94, duration: 0.125 * slow)
                        CubicKeyframe(1.16, duration: 0.1 * slow)
                        CubicKeyframe(1, duration: 0.235 * slow)
                    }
                    KeyframeTrack(\.ring) {
                        LinearKeyframe(0.5, duration: 0.09 * slow)
                        CubicKeyframe(1.75, duration: 0.52 * slow)
                    }
                    KeyframeTrack(\.glow) {
                        LinearKeyframe(0, duration: 0.09 * slow)
                        MoveKeyframe(0.55)
                        LinearKeyframe(0, duration: 0.52 * slow)
                    }
                }
                .scaleEffect(on || calm ? 1 : 0.6)
        }
        .font(.system(size: size, weight: .semibold))
        .onChange(of: music.beat) { _, b in if let b, b.on, b.track == track.id, !calm { beats += 1 } }
    }
}
