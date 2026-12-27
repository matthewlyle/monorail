import SwiftUI

nonisolated struct Colours: Equatable, Sendable {
    let key: Color, keyInk: Color, ink: Color, dim: Color, wash: [Color], tone: String

    /// From the engine's line: the tone, then six digits for each colour.
    init?(_ line: String) {
        let p = line.split(separator: " ")
        guard p.count == 2 else { return nil }
        let d = Array(p[1].utf8), all = stride(from: 0, to: d.count - 5, by: 6).map { Color(hex: String(decoding: d[$0..<$0 + 6], as: UTF8.self)) }
        guard all.count == 40 else { return nil }
        (key, keyInk, ink, dim, wash, tone) = (all[0], all[1], all[2], all[3], Array(all[4...]), String(p[0]))
    }

    static let plain = Colours(grey: 0.11)
    private init(grey: Double) {
        key = Color(white: 0.17); keyInk = .white; ink = .white; dim = Color(white: 0.67)
        wash = Array(repeating: Color(white: grey), count: 36); tone = "dark"
    }
}

nonisolated extension Color {
    init(hex: String) {
        let n = UInt32(hex, radix: 16) ?? 0
        self.init(.sRGB, red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}

extension Animation {
    /// Covers sliding or growing, and closing things.
    static let smooth42 = Animation.spring(duration: 0.42, bounce: 0)
    /// Small things that change shape or arrive.
    static let snappy46 = Animation.spring(duration: 0.46, bounce: 0.16)
}
