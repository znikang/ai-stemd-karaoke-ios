import SwiftUI

/// Under the stage: where the song is, play / 下一首, 原唱／伴唱, 導唱, 升降 Key, 速度.
struct ControlsView: View {
    @ObservedObject var model: KaraokeModel
    @Binding var showLyrics: Bool
    @State private var scrub: Double?

    var body: some View {
        VStack(spacing: 10) {
            // Title and where it is.
            HStack {
                Text(model.current == nil ? "還沒點歌" : model.title).font(.headline).lineLimit(1)
                Spacer()
                if case .loading = model.status { ProgressView().controlSize(.small) }
                if case .error(let e) = model.status { Text(e).font(.caption).foregroundStyle(.red).lineLimit(1) }
            }
            HStack(spacing: 8) {
                Text(clock(scrub ?? model.position)).font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                Slider(value: Binding(get: { scrub ?? model.position }, set: { scrub = $0 }),
                       in: 0...max(1, model.duration)) { editing in
                    if !editing, let s = scrub { model.seek(to: s); scrub = nil }
                }
                .disabled(model.status != .ready)
                Text(clock(model.duration)).font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
            }
            // Big buttons.
            HStack(spacing: 12) {
                Button { model.seek(to: 0) } label: { Image(systemName: "backward.end.fill").frame(width: 44, height: 44) }
                Button { model.togglePlay() } label: {
                    Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 56, height: 48)
                }
                .buttonStyle(.borderedProminent)
                Button {
                    model.setVocals(!model.vocalsOn)
                } label: {
                    VStack(spacing: 0) {
                        Text(model.vocalsOn ? "原唱" : "伴唱").font(.headline)
                        Text(model.separated ? "點一下切換" : "人聲分離中").font(.caption2).foregroundStyle(Theme.dim)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .tint(model.vocalsOn ? Theme.glow2 : Theme.accent)
                Button { model.next() } label: {
                    VStack(spacing: 0) {
                        Image(systemName: "forward.end.fill")
                        Text("下一首").font(.caption2)
                    }
                    .frame(width: 56, height: 48)
                }
                .buttonStyle(.bordered)
            }
            .tint(Theme.text)
            // Key, 導唱, 速度.
            HStack(spacing: 14) {
                Stepper(value: Binding(get: { model.keyShift }, set: { model.setKey($0) }), in: -6...6) {
                    Text("Key \(model.keyShift > 0 ? "+" : "")\(model.keyShift)").font(.subheadline.monospacedDigit())
                }
                .fixedSize()
                Spacer(minLength: 0)
                Menu {
                    ForEach([0.8, 0.85, 0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2], id: \.self) { t in
                        Button(String(format: "%.0f%%", t * 100)) { model.setTempo(Float(t)) }
                    }
                } label: {
                    Label(String(format: "速度 %.0f%%", model.tempo * 100), systemImage: "metronome").font(.subheadline)
                }
            }
            HStack(spacing: 8) {
                Text("導唱").font(.subheadline)
                Slider(value: Binding(get: { Double(model.guide) }, set: { model.setGuide(Float($0)) }), in: 0...0.6)
                    .disabled(!model.separated)
                Button { showLyrics = true } label: { Label("歌詞", systemImage: "text.quote") }
                    .buttonStyle(.bordered).disabled(model.current == nil)
                Button { model.nextBackground() } label: { Image(systemName: "sparkles") }
                    .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(Theme.panel)
    }

    private func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return "\(t / 60):\(String(format: "%02d", t % 60))"
    }
}
