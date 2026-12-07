import SwiftUI

/// 歌詞: the lines (tap = jump there, long-press = 「這行從現在開始」), earlier / later,
/// paste lyrics, and timing them to the vocals with SenseVoice.
struct LyricsSheet: View {
    @ObservedObject var model: KaraokeModel
    @Environment(\.dismiss) private var dismiss
    @State private var pasting = false
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let l = model.lyrics {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(l.sourceLabel + (l.matched.map { String(format: "，對上 %.0f%%", $0 * 100) } ?? ""))
                            .font(.caption).foregroundStyle(Theme.dim)
                        if l.source == "whisper" {
                            Label("這是聽人聲寫出來的歌詞，可能不準確（錯字、漏句）。需要的話按下面「貼上歌詞」貼上正確的歌詞，會自動對好時間。",
                                  systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(.orange)
                        }
                        HStack(spacing: 10) {
                            Button("早 0.5") { model.shiftLyrics(-500) }.buttonStyle(.bordered)
                            Text(String(format: "%+.1f 秒", Double(l.offsetMs ?? 0) / 1000)).monospacedDigit().frame(width: 64)
                            Button("晚 0.5") { model.shiftLyrics(500) }.buttonStyle(.bordered)
                            if (l.offsetMs ?? 0) != 0 || !(l.anchors ?? []).isEmpty {
                                Button("清除") { model.clearTiming() }
                            }
                        }
                        Text("點一行跳到那裡；長按一行 = 這行從現在開始（可以標好幾行，中間自動拉伸）。")
                            .font(.caption).foregroundStyle(Theme.dim)
                    }
                    .padding()
                    ScrollViewReader { proxy in
                        List {
                            ForEach(Array(l.lines.enumerated()), id: \.offset) { i, line in
                                let now = l.lineAt(Int(model.position * 1000)) == i
                                HStack {
                                    Text(clock(l.time(of: i))).font(.caption.monospacedDigit()).foregroundStyle(Theme.dim).frame(width: 44)
                                    Text(line.text).foregroundStyle(now ? Theme.accent : Theme.text)
                                    Spacer()
                                    if (l.anchors ?? []).contains(where: { $0.first == i }) { Image(systemName: "pin.fill").font(.caption) }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { model.seek(to: Double(l.time(of: i)) / 1000 - 1) }
                                .onLongPressGesture { model.anchorLyric(i) }
                                .id(i)
                                .listRowBackground(Theme.card)
                            }
                        }
                        .scrollContentBackground(.hidden)
                        .onAppear { proxy.scrollTo(max(0, l.lineAt(Int(model.position * 1000))), anchor: .center) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.lyricsStatus.isEmpty ? "這首還沒有歌詞" : model.lyricsStatus).font(.headline)
                        Text("可以讓 iPhone 聽人聲把歌詞寫出來（可能不準確），或貼上歌詞讓它對時間（比較準）。這個 App 不會上網找歌詞。")
                            .font(.subheadline).foregroundStyle(Theme.dim)
                        Spacer()
                    }
                    .padding()
                }
                HStack {
                    Button {
                        text = model.lyrics.map { $0.lines.map(\.text).joined(separator: "\n") } ?? ""
                        pasting = true
                    } label: { Label("貼上歌詞", systemImage: "doc.on.clipboard") }
                    .buttonStyle(.bordered)
                    Spacer()
                    if let k = model.current?.key {
                        Button {
                            model.timeLyrics(k)
                        } label: {
                            Label(model.lyricsBusy.contains(k) ? "對時間中…" : (model.lyrics == nil ? "聽人聲寫歌詞" : "重新對時間"),
                                  systemImage: "waveform")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.lyricsBusy.contains(k))
                    }
                }
                .padding()
            }
            .background(Theme.bg)
            .navigationTitle("歌詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("好") { dismiss() } } }
            .sheet(isPresented: $pasting) {
                NavigationStack {
                    TextEditor(text: $text)
                        .padding()
                        .navigationTitle("貼上歌詞")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("取消") { pasting = false } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("對時間") {
                                    if let k = model.current?.key { model.pasteLyrics(text, for: k) }
                                    pasting = false
                                }
                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .safeAreaInset(edge: .top) {
                            Text("一行一句。按「對時間」後，iPhone 會聽人聲把每一句對到唱的地方。").font(.caption).foregroundStyle(Theme.dim).padding(.horizontal)
                        }
                }
            }
        }
    }

    private func clock(_ ms: Int) -> String {
        let s = max(0, ms / 1000)
        return "\(s / 60):\(String(format: "%02d", s % 60))"
    }
}
