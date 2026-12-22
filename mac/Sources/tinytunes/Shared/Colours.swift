import SwiftUI

nonisolated struct Colours: Decodable, Equatable, Sendable {
    let key: Color, keyInk: Color, ink: Color, dim: Color, wash: [Color], tone: String

    private enum Key: String, CodingKey { case key, keyInk = "key_ink", ink, dim, wash, tone }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        key = Color(hex: try c.decode(String.self, forKey: .key))
        keyInk = Color(hex: try c.decode(String.self, forKey: .keyInk))
        ink = Color(hex: try c.decode(String.self, forKey: .ink))
        dim = Color(hex: try c.decode(String.self, forKey: .dim))
        wash = try c.decode([String].self, forKey: .wash).map(Color.init(hex:))
        tone = try c.decode(String.self, forKey: .tone)
    }

    /// For a record with no cover, or one whose colours aren't ready.
    static let plain = Colours(grey: 0.11)
    private init(grey: Double) {
        key = Color(white: 0.17); keyInk = .white; ink = .white; dim = Color(white: 0.67)
        wash = Array(repeating: Color(white: grey), count: 36); tone = "dark"
    }
}

nonisolated extension Color {
    init(hex: String) {
        let n = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(n >> 16) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}

extension Animation {
    /// Covers sliding or growing, and closing things.
    static let smooth42 = Animation.spring(duration: 0.42, bounce: 0)
    /// Small things that change shape or arrive.
    static let snappy46 = Animation.spring(duration: 0.46, bounce: 0.16)
}
