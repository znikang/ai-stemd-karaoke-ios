import SwiftUI

enum Theme {
    static let bg = Color(red: 0.05, green: 0.05, blue: 0.08)
    static let panel = Color(red: 0.10, green: 0.10, blue: 0.14)
    static let card = Color(red: 0.14, green: 0.14, blue: 0.19)
    static let text = Color(red: 0.93, green: 0.93, blue: 0.95)
    static let dim = Color(red: 0.6, green: 0.6, blue: 0.66)
    static let accent = Color(red: 1.0, green: 0.31, blue: 0.55)
    static let glow2 = Color(red: 0.25, green: 0.71, blue: 1.0)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// 字幕 colours: `rest` not sung yet, `sung` the fill (and the countdown dots).
struct SubtitleTheme: Identifiable {
    var name: String
    var rest: Color
    var sung: Color
    var id: String { name }

    static let all = [
        SubtitleTheme(name: "粉紅", rest: Color(hex: 0xE9EBEE), sung: Color(hex: 0xFF4F8B)),
        SubtitleTheme(name: "天藍", rest: Color(hex: 0xE9EBEE), sung: Color(hex: 0x41B6FF)),
        SubtitleTheme(name: "金黃", rest: Color(hex: 0xE9EBEE), sung: Color(hex: 0xFFC93C)),
        SubtitleTheme(name: "翠綠", rest: Color(hex: 0xE9EBEE), sung: Color(hex: 0x3DDC84)),
        SubtitleTheme(name: "經典", rest: Color(hex: 0xFFF3C4), sung: Color(hex: 0xFF4B3E)),
    ]

    static func at(_ i: Int) -> SubtitleTheme { all[max(0, min(all.count - 1, i))] }
}

/// 字幕 size steps (times the automatic size; a line still never runs off the screen).
let subtitleSizes: [(String, Double)] = [("小", 0.8), ("中", 1.0), ("大", 1.2), ("特大", 1.45)]

/// Mixes two colours (0 = a, 1 = b).
func mix(_ a: Color, _ b: Color, _ t: Double) -> Color {
    let ua = UIColor(a), ub = UIColor(b)
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    ua.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    ub.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    let k = CGFloat(max(0, min(1, t)))
    return Color(.sRGB, red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, opacity: a1 + (a2 - a1) * k)
}
