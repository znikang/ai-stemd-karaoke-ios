import SwiftUI

/// 音準評分 on the stage: the original singer's notes scrolling right to left as bars, the
/// room's singing as dots (coloured by how close), and the score so far.
struct PitchLane: View {
    let ref: [Int16]
    let range: (Float, Float)
    let view: ScoreView
    let now: Float
    let key: Int
    let theme: SubtitleTheme
    let height: Double

    static let past: Float = 1.2
    static let ahead: Float = 3.8

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, size in
                let w = Float(size.width), h = Float(size.height)
                ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: CGFloat(h * 0.08)), with: .color(.black.opacity(0.28)))
                let lo = min(range.0, range.1 - 10) - 2 + Float(key)
                let hi = range.1 + 2 + Float(key)
                let nowX = w * 0.24
                func x(_ t: Float) -> Float { nowX + (t - now) / (Self.past + Self.ahead) * w }
                func y(_ m: Float) -> Float { h * (0.92 - 0.84 * max(0, min(1, (m - lo) / (hi - lo)))) }
                let bar = h / (hi - lo) * 0.9
                let hop = Float(RefPitch.hopMs) / 1000
                let first = max(0, Int((now - Self.past) / hop))
                let last = min(ref.count - 1, Int((now + Self.ahead) / hop) + 1)
                var i = first
                while i <= last {
                    if ref[i] <= 0 { i += 1; continue }
                    let start = i
                    var sum: Float = 0
                    while i <= last && ref[i] > 0 && abs(Int(ref[i]) - Int(ref[start])) < 70 { sum += Float(ref[i]) / 100; i += 1 }
                    let m = sum / Float(i - start) + Float(key)
                    let x0 = x(Float(start) * hop), x1 = x(Float(i) * hop)
                    let sung = x1 < nowX
                    ctx.fill(Path(roundedRect: CGRect(x: CGFloat(x0), y: CGFloat(y(m) - bar / 2), width: CGFloat(max(2, x1 - x0 - 1)), height: CGFloat(bar)),
                                  cornerRadius: CGFloat(bar / 2)),
                             with: .color((sung ? theme.sung : .white).opacity(sung ? 0.45 : 0.55)))
                }
                var line = Path()
                line.move(to: CGPoint(x: CGFloat(nowX), y: CGFloat(h * 0.04)))
                line.addLine(to: CGPoint(x: CGFloat(nowX), y: CGFloat(h * 0.96)))
                ctx.stroke(line, with: .color(.white.opacity(0.7)), lineWidth: 2)
                let off = Color(hex: 0xFF6B6B)
                for p in view.trail {
                    let px = x(p.t)
                    if px < 0 || px > nowX + 4 { continue }
                    let fade = 1 - max(0, min(1, (now - p.t) / Self.past)) * 0.6
                    let r = bar * 0.55
                    ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(px - r), y: CGFloat(y(p.midi) - r), width: CGFloat(2 * r), height: CGFloat(2 * r))),
                             with: .color(mix(off, theme.sung, Double(p.hit)).opacity(Double(fade))))
                }
            }
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(view.score)").font(.system(size: min(48, max(14, height * 0.32)), weight: .bold)).foregroundStyle(Theme.text)
                if !view.active {
                    Text("伴唱時評分").font(.system(size: min(16, max(9, height * 0.12)))).foregroundStyle(Theme.dim)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
        }
    }
}

/// The phrase just sung, popped top-left as it ends: its score and a word.
struct PhrasePop: View {
    let phrase: PhraseScore?
    let size: Double
    @State private var shown: PhraseScore?
    @State private var visible = false

    var body: some View {
        Group {
            if let p = shown, visible {
                let (word, color): (String, Color) = p.score >= 90 ? ("完美", Color(hex: 0xFFD54F))
                    : p.score >= 75 ? ("很棒", Color(hex: 0x81C784)) : p.score >= 55 ? ("不錯", Color(hex: 0x64B5F6)) : ("加油", Color(hex: 0xFF8A80))
                VStack(alignment: .leading, spacing: 0) {
                    Text(word).font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(color)
                    Text("\(p.score)").font(.system(size: size, weight: .bold)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                .transition(.scale(scale: 0.6, anchor: .topLeading).combined(with: .opacity))
            }
        }
        .onChange(of: phrase?.seq) { _, _ in
            guard let p = phrase else { return }
            shown = p
            withAnimation(.spring(response: 0.35, dampingFraction: 0.45)) { visible = true }
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if shown?.seq == p.seq { withAnimation(.easeOut(duration: 0.4)) { visible = false } }
            }
        }
    }
}

/// The end of a song: the score, big, for a few seconds.
struct ScoreResultCard: View {
    let result: ScoreResult?
    let size: Double
    let theme: SubtitleTheme

    var body: some View {
        Group {
            if let r = result {
                let word = r.score >= 95 ? "完美！" : r.score >= 85 ? "太厲害了" : r.score >= 70 ? "唱得很好" : r.score >= 50 ? "不錯喔" : "再接再厲"
                VStack(spacing: 4) {
                    Text(r.title).font(.system(size: size * 0.18)).foregroundStyle(Theme.dim).lineLimit(1)
                    Text("\(r.score) 分").font(.system(size: size, weight: .bold)).foregroundStyle(theme.sung)
                    Text(r.best ? "\(word)　新紀錄！" : word).font(.system(size: size * 0.24, weight: .bold)).foregroundStyle(Theme.text)
                }
                .padding(.horizontal, 32).padding(.vertical, 16)
                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: result)
    }
}
