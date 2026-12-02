import SwiftUI

/// The screen people look at: the animated background and the KTV subtitles, the pitch
/// lane and scores while 音準評分 is on. Also what the TV shows (ExternalDisplay).
struct StageView: View {
    @ObservedObject var model: KaraokeModel
    /// Smooth play position between the engine polls (~30 Hz).
    @State private var anchor = (pos: 0.0, at: Date())

    private func pos(_ d: Date) -> Double {
        model.playing ? anchor.pos + min(0.25, d.timeIntervalSince(anchor.at)) * Double(model.tempo) : model.position
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                BackgroundView(theme: model.background, pulse: { d in
                    Pulse.at(pos(d), beats: model.beats, level: model.playing ? model.level : 0, playing: model.playing)
                }, skip: model.bgSkip)
                TimelineView(.animation(paused: !model.playing)) { tl in
                    let now = pos(tl.date)
                    ZStack {
                        if let l = model.lyrics, l.hasSync {
                            Subtitles(frame: KtvLayout.frame(l, Int(now * 1000), model.vocal),
                                      theme: SubtitleTheme.at(model.subtitleTheme), scale: model.subtitleScale, w: w, h: h)
                        } else {
                            TitleCard(model: model, w: w, h: h)
                        }
                        if model.scoring, model.separated, let ref = model.pitch, let range = model.pitchRange, let view = model.score {
                            let laneH = min(220, max(56, h * 0.24))
                            VStack(alignment: .leading, spacing: 6) {
                                PitchLane(ref: ref, range: range, view: view, now: Float(now), key: model.keyShift,
                                          theme: SubtitleTheme.at(model.subtitleTheme), height: laneH)
                                    .frame(height: laneH)
                                PhrasePop(phrase: view.phrase, size: min(72, max(20, h * 0.09)))
                                Spacer()
                            }
                            .padding(.horizontal, w * 0.03)
                            .padding(.top, h * 0.04)
                        }
                    }
                }
                if !model.lyricsStatus.isEmpty, model.lyrics?.hasSync == true {
                    VStack {
                        HStack {
                            Spacer()
                            Text(model.lyricsStatus)
                                .font(.system(size: min(22, max(11, h * 0.035))))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer()
                    }
                    .padding(.top, model.scoring && model.pitch != nil ? h * 0.04 + min(220, max(56, h * 0.24)) + 6 : h * 0.02)
                    .padding(.trailing, w * 0.02)
                }
                ScoreResultCard(result: model.scoreResult, size: min(140, max(28, h * 0.16)), theme: SubtitleTheme.at(model.subtitleTheme))
            }
            .clipped()
        }
        .background(Theme.bg)
        .onChange(of: model.position) { _, p in anchor = (p, Date()) }
    }
}

/// No timed lyrics (yet): the title, and what the lyrics work is doing.
private struct TitleCard: View {
    @ObservedObject var model: KaraokeModel
    let w: Double, h: Double

    var body: some View {
        let size = min(96, max(18, h * 0.085 * model.subtitleScale))
        VStack(alignment: .leading, spacing: 6) {
            Spacer()
            let title = model.current == nil ? "點一首歌開始" : model.title
            OutlinedText(text: Text(title).foregroundColor(Theme.text), plain: title, size: size, align: .leading)
            let note = !model.lyricsStatus.isEmpty ? model.lyricsStatus
                : (model.lyrics != nil ? "歌詞還沒對時間" : (model.current != nil && !model.separated ? "原曲播放中，人聲分好會自動切換" : ""))
            if !note.isEmpty {
                Text(note).font(.system(size: size * 0.4)).foregroundStyle(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, w * 0.06)
        .padding(.vertical, h * 0.08)
    }
}

/// The two KTV rows, the countdown dots and the 前奏／間奏 label.
private struct Subtitles: View {
    let frame: KtvFrame
    let theme: SubtitleTheme
    let scale: Double
    let w: Double, h: Double

    private func em(_ l: KtvLine?) -> Double {
        l?.pieces.reduce(0) { $0 + (($1.text.unicodeScalars.first?.value ?? 0) >= 0x2E80 ? 1 : 0.55) } ?? 0
    }

    var body: some View {
        let ems = max(em(frame.top), em(frame.bottom), 8)
        let size = min(120, max(14, min(h * 0.1 * scale, w * 0.88 / ems)))
        ZStack {
            if let label = frame.label {
                Text(label).font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(Theme.text.opacity(0.85))
            }
            VStack(spacing: size * 0.35) {
                Spacer()
                row(frame.top, align: .leading, dots: frame.dots > 0 && frame.dotsRow == 0 ? frame.dots : 0, size: size)
                row(frame.bottom, align: .trailing, dots: frame.dots > 0 && frame.dotsRow == 1 ? frame.dots : 0, size: size)
            }
            .padding(.horizontal, w * 0.05)
            .padding(.vertical, h * 0.07)
        }
    }

    private func row(_ line: KtvLine?, align: HorizontalAlignment, dots: Int, size: Double) -> AnyView {
        if let line {
            var t = Text("")
            if dots > 0 { t = t + Text(String(repeating: "●", count: dots) + " ").foregroundColor(theme.sung) }
            for p in line.pieces { t = t + Text(p.text).foregroundColor(mix(theme.rest, theme.sung, p.done)) }
            let plain = (dots > 0 ? String(repeating: "●", count: dots) + " " : "") + line.pieces.map(\.text).joined()
            return AnyView(OutlinedText(text: t, plain: plain, size: size, align: align))
        } else {
            return AnyView(Text(" ").font(.system(size: size, weight: .bold)))
        }
    }
}

/// Text with a dark outline under it, readable on any background (and on a TV).
struct OutlinedText: View {
    let text: Text
    var plain: String? = nil
    let size: Double
    let align: HorizontalAlignment

    var body: some View {
        let stroke = size * 0.07
        let font = Font.system(size: size, weight: .heavy)
        let outline = Text(plain ?? "").font(font).foregroundColor(.black)
        ZStack {
            if plain != nil {
                ForEach(0..<8, id: \.self) { i in
                    let a = Double(i) / 8 * 2 * .pi
                    outline.offset(x: cos(a) * stroke, y: sin(a) * stroke)
                }
            }
            text.font(font).shadow(color: .black.opacity(0.6), radius: 4, y: 2)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
    }
}
