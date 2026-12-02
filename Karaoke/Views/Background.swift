import SwiftUI

/// 背景 themes, drawn live every frame (nothing rendered ahead, nothing stored).
enum BgTheme: String, CaseIterable, Identifiable {
    case auto, glow, animals, particles, stars, fire
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "輪播"
        case .glow: return "漸層流動"
        case .animals: return "小動物"
        case .particles: return "粒子"
        case .stars: return "星空"
        case .fire: return "火焰"
        }
    }
    static let rotation: [BgTheme] = [.glow, .particles, .fire, .stars, .animals]
}

/// What moves the picture at one moment: the song's beats and the output level.
struct Pulse {
    var level: Float = 0
    var hasBeats = false
    var phase: Double = 0      // beat index + fraction
    var beatFrac: Float = 0
    var beatInBar = 0
    var bar = 0
    var downbeat = false
    var beatPulse: Float = 0   // 1 on the beat, decaying
    var period: Float = 0.5    // seconds per beat
    var amount: Float = 0      // 0 paused .. 1 playing

    var bass: Float { level }
    var drums: Float { min(1, level * (0.6 + 0.6 * beatPulse)) }
    var other: Float { level * 0.8 }
    var vocals: Float { level * 0.6 }
    var hit: Float { beatPulse * level }
    /// Which section of the song (輪播 changes theme every 16 bars).
    var section: Int { hasBeats ? bar / 16 : 0 }

    static func at(_ pos: Double, beats: BeatFile?, level: Float, playing: Bool) -> Pulse {
        var p = Pulse(level: level, amount: playing ? 1 : 0)
        guard let b = beats, b.beats.count >= 4, playing else { return p }
        let bs = b.beats
        // The beat at or before pos.
        var lo = 0, hi = bs.count - 1
        if pos < bs[0] { return p }
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if bs[m] <= pos { lo = m } else { hi = m - 1 }
        }
        let i = lo
        let next = i + 1 < bs.count ? bs[i + 1] : bs[i] + 60 / max(b.bpm, 1)
        let len = max(0.2, next - bs[i])
        let frac = Float((pos - bs[i]) / len)
        p.hasBeats = true
        p.phase = Double(i) + Double(frac)
        p.beatFrac = frac
        let rel = i - b.downbeat
        p.beatInBar = ((rel % 4) + 4) % 4
        p.bar = rel >= 0 ? rel / 4 : (rel - 3) / 4
        p.downbeat = p.beatInBar == 0
        p.beatPulse = exp(-frac * 5)
        p.period = Float(len)
        return p
    }
}

/// Repeatable pseudo-random 0..1 for (seed, salt), the same as the Android app's.
func rnd(_ seed: Int, _ salt: Int) -> Float {
    var x = Int32(truncatingIfNeeded: seed &* 374_761_393 &+ salt &* 668_265_263)
    x = (x ^ Int32(bitPattern: UInt32(bitPattern: x) >> 13)) &* 1_274_126_177
    x = x ^ Int32(bitPattern: UInt32(bitPattern: x) >> 16)
    return Float(x & 0xFFFFFF) / 16_777_216
}

/// The stage background: `theme` animated by the frame clock, pulsing on the beats and
/// with the output level. 輪播 changes theme every 16 bars with a song (else every 45 s).
struct BackgroundView: View {
    var theme: BgTheme
    var pulse: (Date) -> Pulse
    var skip: Int = 0
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let t = Float(tl.date.timeIntervalSince(start))
                let p = pulse(tl.date)
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.bg))
                if theme != .auto {
                    draw(theme, &ctx, size, t, p)
                } else {
                    let rot = BgTheme.rotation
                    if p.hasBeats {
                        let n = p.section + skip
                        draw(rot[((n % rot.count) + rot.count) % rot.count], &ctx, size, t, p)
                    } else {
                        let r = t / 45 + Float(skip)
                        let n = Int(floor(r))
                        let into = (r - Float(n)) * 45
                        draw(rot[n % rot.count], &ctx, size, t, p)
                        let fade = (into - 43) / 2
                        if fade > 0 {
                            ctx.drawLayer { l in
                                l.opacity = Double(min(1, fade))
                                l.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.bg))
                                draw(rot[(n + 1) % rot.count], &l, size, t, p)
                            }
                        }
                    }
                }
                // Each bar start lights the stage a little.
                let flash = p.amount * (p.downbeat ? 0.06 * p.beatPulse : 0)
                if flash > 0.004 {
                    let c = CGPoint(x: size.width / 2, y: size.height * 0.45)
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                        Gradient(colors: [.white.opacity(Double(flash)), .clear]), center: c, startRadius: 0,
                        endRadius: max(size.width, size.height) * 0.75))
                }
            }
        }
    }

    private func draw(_ th: BgTheme, _ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        switch th {
        case .glow, .auto: drawGlow(&ctx, size, t, p)
        case .particles: drawParticles(&ctx, size, t, p)
        case .stars: drawStars(&ctx, size, t, p)
        case .fire: drawFire(&ctx, size, t, p)
        case .animals: drawAnimals(&ctx, size, t, p)
        }
    }

    // MARK: 漸層流動

    private func drawGlow(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        let w = Double(size.width), h = Double(size.height), r = max(w, h)
        let a = Double(t) / 24 * 2 * .pi
        let palettes: [[Color]] = [
            [Theme.accent, Theme.glow2, Color(hex: 0x8E5BFF)],
            [Color(hex: 0xFFB13C), Color(hex: 0xFF4F8B), Color(hex: 0xFFE066)],
            [Color(hex: 0x2EE6C5), Color(hex: 0x5B8CFF), Color(hex: 0xB45BFF)],
        ]
        let pal = palettes[p.hasBeats ? ((p.bar / 4) % palettes.count + palettes.count) % palettes.count : 0]
        let c1 = CGPoint(x: w * (0.3 + 0.2 * cos(a)), y: h * (0.4 + 0.25 * sin(a)))
        let c2 = CGPoint(x: w * (0.7 + 0.2 * cos(a + .pi)), y: h * (0.6 + 0.25 * sin(a * 2)))
        let c3 = CGPoint(x: w * (0.5 + 0.3 * sin(a * 0.7)), y: h * (0.2 + 0.15 * cos(a * 1.3)))
        let rect = Path(CGRect(origin: .zero, size: size))
        func glow(_ c: Color, _ alpha: Float, _ at: CGPoint, _ rad: Double) {
            ctx.fill(rect, with: .radialGradient(Gradient(colors: [c.opacity(Double(alpha)), .clear]), center: at, startRadius: 0, endRadius: rad))
        }
        glow(pal[0], 0.22 + 0.45 * p.bass, c1, r * Double(0.42 + 0.22 * p.bass + 0.05 * p.beatPulse))
        glow(pal[1], 0.2 + 0.38 * p.other, c2, r * Double(0.42 + 0.16 * p.other))
        glow(pal[2], 0.12 + 0.35 * p.vocals, c3, r * Double(0.3 + 0.12 * p.vocals))
    }

    // MARK: 粒子

    private func drawParticles(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        let w = Float(size.width), h = Float(size.height)
        let rect = Path(CGRect(origin: .zero, size: size))
        ctx.fill(rect, with: .linearGradient(Gradient(colors: [Color(hex: 0x0B0D1A), Color(hex: 0x1A1030)]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        let cx = w / 2, cy = h / 2
        if p.downbeat && p.beatPulse > 0.02 {
            let rr = CGFloat(max(w, h) * (0.05 + 0.6 * p.beatFrac))
            ctx.stroke(Path(ellipseIn: CGRect(x: CGFloat(cx) - rr, y: CGFloat(cy) - rr, width: rr * 2, height: rr * 2)),
                       with: .color(.white.opacity(Double(0.22 * p.beatPulse))), lineWidth: CGFloat(min(w, h) * 0.006))
        }
        let colors = [Theme.accent, Theme.glow2, Color(hex: 0xFFC93C), Color(hex: 0x3DDC84)]
        let burst = 0.07 * p.beatPulse + 0.04 * p.hit
        for i in 0..<90 {
            let speed = 0.02 + 0.05 * rnd(i, 1)
            var y = h * (1.1 - (rnd(i, 2) + t * speed).truncatingRemainder(dividingBy: 1.2))
            var x = w * rnd(i, 3) + sin(t * (0.3 + rnd(i, 4)) + Float(i)) * w * 0.02
            x += (x - cx) * burst
            y += (y - cy) * burst
            let tw = 0.5 + 0.5 * sin(t * (1.5 + 2 * rnd(i, 5)) + Float(i) * 1.7)
            let rad = min(w, h) * (0.004 + 0.01 * rnd(i, 6)) * (1 + p.bass * 0.8)
            dot(&ctx, x, y, rad * 3, colors[i % colors.count].opacity(Double(min(1, (0.15 + 0.6 * tw) * (0.5 + 0.5 * p.other)))))
            dot(&ctx, x, y, rad, .white.opacity(Double(0.4 + 0.5 * tw)))
        }
    }

    private func dot(_ ctx: inout GraphicsContext, _ x: Float, _ y: Float, _ r: Float, _ c: Color) {
        ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(x - r), y: CGFloat(y - r), width: CGFloat(2 * r), height: CGFloat(2 * r))), with: .color(c))
    }

    // MARK: 火焰

    private func flicker(_ t: Float, _ seed: Int) -> Float {
        let a = rnd(seed, 11) * 6.28
        return 0.5 * sin(t * (5.1 + rnd(seed, 12) * 2) + a) + 0.3 * sin(t * (8.7 + rnd(seed, 13) * 3) + a * 1.7) +
            0.2 * sin(t * (13.3 + rnd(seed, 14) * 4) + a * 2.3)
    }

    /// A fire along the bottom: the flames jump on each beat (higher on the bar start),
    /// glow with the level, and throw sparks up.
    private func drawFire(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        let w = Float(size.width), h = Float(size.height)
        let cx = w / 2, base = h * 1.02, fireW = w * 0.95
        let tall = min(h * 0.42, w * 0.9)
        let beat = Int(floor(p.phase))
        let jump = p.beatPulse * (p.downbeat ? 0.55 : 0.38)
        let heat = min(1, 0.35 + 0.4 * p.bass + 0.25 * p.drums)
        let rect = Path(CGRect(origin: .zero, size: size))
        ctx.fill(rect, with: .linearGradient(Gradient(colors: [Color(hex: 0x07040A), Color(hex: 0x1C0806), Color(hex: 0x3A0E05)]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        var glowCtx = ctx
        glowCtx.blendMode = .plusLighter
        glowCtx.fill(rect, with: .radialGradient(
            Gradient(colors: [Color(hex: 0xFF5A1F).opacity(Double(0.18 + 0.35 * heat + 0.15 * p.beatPulse)), .clear]),
            center: CGPoint(x: CGFloat(cx), y: CGFloat(base)), startRadius: 0,
            endRadius: CGFloat(max(w, h) * (0.55 + 0.12 * p.bass + 0.06 * p.beatPulse))))
        let layers: [(Color, Float)] = [(Color(hex: 0xC62828), 1), (Color(hex: 0xFF6D00), 0.8), (Color(hex: 0xFFB300), 0.58), (Color(hex: 0xFFF3B0), 0.34)]
        let tongues = 9
        for (layer, lc) in layers.enumerated() {
            let (color, k) = lc
            for i in 0..<tongues {
                let u = (Float(i) + 0.5) / Float(tongues)
                let edge = sin(u * .pi)
                let x = cx + (u - 0.5) * fireW * (0.55 + 0.45 * k) + flicker(t * 0.3, i * 7 + 3) * w * 0.01
                let kick: Float = rnd(i, beat) < 0.25 + 0.5 * p.hit ? 1 + 0.6 * p.hit : 1
                let f = flicker(t, i * 31 + layer * 5)
                let tongue = tall * (0.45 + 0.55 * edge) * (0.55 + 0.45 * rnd(i, 21)) * k * (1 + 0.12 * f + jump * kick + 0.15 * p.drums)
                let hw = fireW / Float(tongues) * (0.95 + 0.4 * rnd(i, 22)) * (0.6 + 0.4 * k)
                let sway = (flicker(t * 0.7, i * 13 + layer) * 0.55 + 0.25 * f) * hw
                let tip = CGPoint(x: CGFloat(x + sway), y: CGFloat(base - tongue))
                var path = Path()
                path.move(to: CGPoint(x: CGFloat(x - hw), y: CGFloat(base)))
                path.addCurve(to: tip, control1: CGPoint(x: CGFloat(x - hw), y: CGFloat(base - tongue * 0.35)),
                              control2: CGPoint(x: CGFloat(x - hw * 0.45 + sway * 0.5), y: CGFloat(base - tongue * 0.72)))
                path.addCurve(to: CGPoint(x: CGFloat(x + hw), y: CGFloat(base)),
                              control1: CGPoint(x: CGFloat(x + hw * 0.45 + sway * 0.5), y: CGFloat(base - tongue * 0.72)),
                              control2: CGPoint(x: CGFloat(x + hw), y: CGFloat(base - tongue * 0.35)))
                path.closeSubpath()
                let a = Double(min(0.95, 0.55 + 0.35 * heat))
                glowCtx.fill(path, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(a), color.opacity(a)]),
                                                         startPoint: tip, endPoint: CGPoint(x: tip.x, y: CGFloat(base))))
            }
        }
        for i in 0..<46 {
            let life = 1.8 + 1.6 * rnd(i, 31)
            let ph = (t / life + rnd(i, 32)).truncatingRemainder(dividingBy: 1)
            let x = cx + (rnd(i, 33) - 0.5) * fireW * 0.8 + sin(t * (1.5 + rnd(i, 34) * 2) + Float(i)) * w * 0.035 * (0.3 + ph)
            let y = base - tall * 0.2 - ph * h * (0.55 + 0.35 * rnd(i, 35))
            let lit = (1 - ph) * (0.35 + 0.4 * p.drums + 0.6 * p.hit + 0.3 * p.beatPulse)
            if lit < 0.02 { continue }
            let rad = min(w, h) * (0.003 + 0.004 * rnd(i, 36))
            let c = rnd(i, 37) < 0.5 ? Color(hex: 0xFFC14D) : Color(hex: 0xFF7A2E)
            dot(&glowCtx, x, y, rad * 3.5, c.opacity(Double(min(1, lit * 0.45))))
            dot(&glowCtx, x, y, rad, Color(hex: 0xFFF4D0).opacity(Double(min(1, lit))))
        }
    }

    // MARK: 星空

    private func drawStars(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        let w = Float(size.width), h = Float(size.height)
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [Color(hex: 0x050814), Color(hex: 0x101A3A), Color(hex: 0x1E1438)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        let beat = Int(floor(p.phase))
        for i in 0..<160 {
            let depth = 0.3 + 0.7 * rnd(i, 1)
            let x = ((rnd(i, 2) * w - t * w * 0.006 * depth).truncatingRemainder(dividingBy: w) + w).truncatingRemainder(dividingBy: w)
            let y = rnd(i, 3) * h * 0.9
            let tw = 0.55 + 0.45 * sin(t * (0.8 + 2.5 * rnd(i, 4)) + Float(i))
            let rad = min(w, h) * 0.0025 * depth * (1 + 0.6 * p.other)
            dot(&ctx, x, y, rad, .white.opacity(Double((0.3 + 0.7 * tw) * depth)))
            if p.beatPulse > 0.02 && rnd(i, beat) < 0.05 + 0.1 * p.drums {
                dot(&ctx, x, y, rad * 5, .white.opacity(Double(0.35 * p.beatPulse)))
            }
        }
        let k = Int(floor(t / 7)), q = t / 7 - Float(k)
        if q < 0.18 {
            let sx = w * (0.15 + 0.6 * rnd(k, 7)), sy = h * (0.05 + 0.3 * rnd(k, 8))
            let head = CGPoint(x: CGFloat(sx + w * 0.35 * (q / 0.18)), y: CGFloat(sy + h * 0.15 * (q / 0.18)))
            let tail = CGPoint(x: head.x - CGFloat(w * 0.08), y: head.y - CGFloat(h * 0.035))
            var line = Path()
            line.move(to: tail)
            line.addLine(to: head)
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.9)]), startPoint: tail, endPoint: head),
                       style: StrokeStyle(lineWidth: CGFloat(min(w, h) * 0.004), lineCap: .round))
        }
        let mx = w * 0.82, my = h * 0.18
        dot(&ctx, mx, my, min(w, h) * (0.14 + 0.04 * p.bass), Color(hex: 0xFFF4D6).opacity(Double(0.1 + 0.15 * p.bass)))
        dot(&ctx, mx, my, min(w, h) * 0.07, Color(hex: 0xFFF4D6))
    }

    // MARK: 小動物

    private static let animals = ["🐈‍⬛", "🐕", "🐩", "🐇", "🦆", "🐤", "🐧", "🐿️", "🦔", "🐖", "🐑", "🐈"]

    /// A bright day; little animals hop across the meadow above the subtitles, landing on
    /// every beat with a song.
    private func drawAnimals(_ ctx: inout GraphicsContext, _ size: CGSize, _ t: Float, _ p: Pulse) {
        let w = Float(size.width), h = Float(size.height)
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [Color(hex: 0x7EC8F2), Color(hex: 0xBFE6FA), Color(hex: 0xE6F6FF)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.62)))
        dot(&ctx, w * 0.84, h * 0.17, min(w, h) * (0.12 + 0.04 * p.bass), Color(hex: 0xFFF1A8).opacity(Double(0.35 + 0.3 * p.bass)))
        dot(&ctx, w * 0.84, h * 0.17, min(w, h) * 0.075, Color(hex: 0xFFE066))
        for i in 0..<5 {
            let cw = w * (0.12 + 0.08 * rnd(i, 21))
            let x = (rnd(i, 22) * (w + cw) + t * w * (0.006 + 0.006 * rnd(i, 23))).truncatingRemainder(dividingBy: w + cw) - cw / 2
            let y = h * (0.08 + 0.25 * rnd(i, 24))
            ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(x - cw / 2), y: CGFloat(y - cw * 0.12), width: CGFloat(cw), height: CGFloat(cw * 0.28))), with: .color(.white.opacity(0.85)))
            dot(&ctx, x - cw * 0.12, y - cw * 0.08, cw * 0.2, .white.opacity(0.85))
            dot(&ctx, x + cw * 0.15, y - cw * 0.05, cw * 0.15, .white.opacity(0.85))
        }
        hill(&ctx, w, h, 0.5, 0.05, 0.9, t * 0.004, Color(hex: 0x8FD694))
        hill(&ctx, w, h, 0.6, 0.022, 1.7, 0, Color(hex: 0x63BE73))
        ctx.fill(Path(CGRect(x: 0, y: CGFloat(h * 0.625), width: CGFloat(w), height: CGFloat(h))), with: .color(Color(hex: 0x3F8F55)))

        let ground = h * 0.6
        let unit = min(w, h) * 0.12
        let onBeat = p.hasBeats
        let clock = onBeat ? p.phase : Double(t)
        let interval = onBeat ? 8.0 : 3.2
        let perHop = p.period < 0.4 ? 2.0 : 1.0
        let first = Int(floor((clock - (onBeat ? 260.0 : 60.0)) / interval))
        let last = Int(floor(clock / interval))
        if last < first { return }
        for k in first...last {
            let animal = Self.animals[min(Self.animals.count - 1, Int(rnd(k, 5) * Float(Self.animals.count)))]
            let hgt = unit * (0.75 + 0.3 * rnd(k, 2))
            let dir: Float = rnd(k, 3) < 0.5 ? 1 : -1
            let stride = hgt * (0.22 + 0.1 * rnd(k, 1))
            let age = clock - Double(k) * interval
            if age < 0 { continue }
            let u = onBeat ? age / perHop + 0.7 : age / (0.42 + 0.18 * Double(rnd(k, 6)))
            let n = floor(u)
            let q = Float(u - n)
            let move: Float = q < 0.7 ? smooth(q / 0.7) : 1
            let travelled = Float(n) * stride + move * stride - hgt
            if travelled > w + hgt { continue }
            let cx = dir > 0 ? travelled : w - travelled
            let footY = ground + (rnd(k, 4) - 0.5) * h * 0.035
            let air: Float = q < 0.7 ? sin(.pi * q / 0.7) : 0
            let jump = onBeat ? (0.06 + 0.26 * p.drums) * p.amount : 0.08 + 0.22 * p.drums
            let lift = air * hgt * jump
            let sh = 1 - 0.4 * air * min(1, jump / 0.3)
            ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(cx - hgt * 0.38 * sh), y: CGFloat(footY - hgt * 0.03),
                                            width: CGFloat(hgt * 0.76 * sh), height: CGFloat(hgt * 0.06))), with: .color(.black.opacity(0.16)))
            var a = ctx
            a.translateBy(x: CGFloat(cx), y: CGFloat(footY - lift))
            // Apple's animal emoji face left: walking right means mirrored.
            a.scaleBy(x: CGFloat(dir > 0 ? -1 : 1), y: 1)
            a.draw(Text(animal).font(.system(size: CGFloat(hgt))), at: .zero, anchor: .bottom)
        }
    }

    private func smooth(_ x: Float) -> Float { x * x * (3 - 2 * x) }

    private func hill(_ ctx: inout GraphicsContext, _ w: Float, _ h: Float, _ base: Float, _ amp: Float, _ waves: Float, _ shift: Float, _ c: Color) {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: CGFloat(h)))
        var x: Float = 0
        while x <= w {
            path.addLine(to: CGPoint(x: CGFloat(x), y: CGFloat(h * (base + amp * sin((x / w * waves + shift) * 2 * .pi)))))
            x += w / 60
        }
        path.addLine(to: CGPoint(x: CGFloat(w), y: CGFloat(h)))
        path.closeSubpath()
        ctx.fill(path, with: .color(c))
    }
}
