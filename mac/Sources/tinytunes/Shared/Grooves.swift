import SwiftUI

/// The app's name over a record that rises from the bottom edge, which only shows where a soft light catches its grooves.
/// `light` is where the light leans, from -1 to 1 each way. The sign-in button sits where the record's label would be.
struct Grooves: View {
    let light: CGSize, phone: Bool, calm: Bool
    @State private var here = false
    @State private var breath = false
    @State private var plate: CGImage?
    @Environment(\.displayScale) private var scale

    /// Slow, and it never swings past.
    private var follow: Animation? { calm ? nil : .spring(duration: 2.86 * slow, bounce: 0) }

    var body: some View {
        GeometryReader { g in
            let far = phone ? g.size.height * 0.73 : g.size.height * 1.055
            ZStack {
                if let plate {
                    Image(decorative: plate, scale: scale).frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                        .mask { shine(far, g.size) }.mask { glow(far, g.size) }
                        .transition(.opacity.animation(.easeInOut(duration: 1.6 * slow).delay(0.8 * slow)))
                }
                name.offset(y: phone ? -16 : -10)
            }
            .frame(width: g.size.width, height: g.size.height)
            .task(id: g.size) { plate = await Self.press(g.size, scale, label: phone ? 172 : 176, edge: far) }
        }
        .animation(follow, value: light)
        .allowsHitTesting(false)
        .onAppear {
            here = true
            if !calm { withAnimation(.easeInOut(duration: 5 * slow).repeatForever(autoreverses: true)) { breath = true } }
        }
    }

    /// Bright towards the light, and a little on the far side, as on a real record.
    private func shine(_ far: CGFloat, _ s: CGSize) -> some View {
        AngularGradient(stops: [(0, 1), (0.06, 0.5), (0.14, 0.1), (0.25, 0.03), (0.4, 0.06), (0.5, 0.42), (0.6, 0.06), (0.75, 0.03), (0.86, 0.1), (0.94, 0.5), (1, 1)].map { .init(color: .black.opacity($0.1), location: $0.0) }, center: .center)
            .frame(width: far * 2.1, height: far * 2.1)
            .rotationEffect(.radians(-.pi / 2 + light.width * 0.42))
            .rotationEffect(.radians(calm ? 0 : (breath ? 1 : -1) * (phone ? 0.14 : 0.05)))
            .position(x: s.width / 2, y: s.height)
    }
    private func glow(_ far: CGFloat, _ s: CGSize) -> some View {
        RadialGradient(stops: [(0, 0.9), (0.45, 0.6), (0.75, 0.2), (1, 0)].map { .init(color: .black.opacity($0.1), location: $0.0) }, center: .center, startRadius: 0, endRadius: far * 1.12)
            .frame(width: far * 2.24, height: far * 2.24)
            .position(x: s.width / 2 + light.width * 90, y: s.height + light.height * 50)
    }

    private var name: some View {
        let size: CGFloat = phone ? 60 : 88, t = Text(Say.app).font(.system(size: size, weight: .semibold, design: .rounded)).tracking(-size * 0.029).fixedSize().padding(40)
        return t.foregroundStyle(Color(red: 0.553, green: 0.553, blue: 0.573))
            .overlay {
                RadialGradient(stops: [.init(color: .white, location: 0.22), .init(color: .white.opacity(0), location: 1)], center: .center, startRadius: 0, endRadius: 340)
                    .frame(width: 680, height: 680).offset(x: light.width * (phone ? 90 : 190), y: light.height * 40 - 14)
                    .mask { t }.accessibilityHidden(true)
            }
            .blur(radius: here || calm ? 0 : 9).opacity(here ? 1 : 0)
            .animation(.easeInOut(duration: 1.1 * slow).delay(0.25 * slow), value: here)
            .accessibilityAddTraits(.isHeader)
    }

    /// The top half of a record: fine grooves, each a little louder and quieter as it goes round, with gaps between the songs.
    @concurrent private nonisolated static func press(_ s: CGSize, _ scale: CGFloat, label: CGFloat, edge: CGFloat) async -> CGImage? {
        guard s.width > 1, s.height > 1, let c = CGContext(data: nil, width: Int(s.width * scale), height: Int(min(s.height, edge) * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale)
        c.setLineWidth(0.8)
        var seed = 11
        func some() -> CGFloat { seed = seed * 16807 % 2147483647; return CGFloat(seed) / 2147483647 }
        let gaps: [CGFloat] = [222, 262, 318, 366, 428, 490, 566, 650, 742, 830, 930, 1020, 1120], middle = CGPoint(x: s.width / 2, y: 0)
        for r in stride(from: label, to: edge, by: 3.4) where !gaps.contains(where: { abs($0 - r) < 4 }) {
            let base = 0.35 + some() * 0.35
            var a: CGFloat = 0
            while a < .pi {
                let next = min(.pi, a + 0.25 + some() * 0.9)
                c.setStrokeColor(gray: 1, alpha: base * (0.55 + some() * 0.45))
                c.addArc(center: middle, radius: r, startAngle: a, endAngle: next, clockwise: false)
                c.strokePath()
                a = next
            }
        }
        return c.makeImage()
    }
}
