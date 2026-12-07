import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: KaraokeModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("字幕") {
                    Picker("大小", selection: $model.subtitleScale) {
                        ForEach(subtitleSizes, id: \.1) { Text($0.0).tag($0.1) }
                    }
                    .pickerStyle(.segmented)
                    Picker("顏色", selection: $model.subtitleTheme) {
                        ForEach(Array(SubtitleTheme.all.enumerated()), id: \.offset) { i, t in
                            HStack {
                                Circle().fill(t.sung).frame(width: 14, height: 14)
                                Text(t.name)
                            }
                            .tag(i)
                        }
                    }
                }
                Section("背景") {
                    Picker("預設背景", selection: $model.defaultBackground) {
                        ForEach(BgTheme.allCases) { Text($0.label).tag($0) }
                    }
                    if model.current != nil {
                        Picker("這首歌", selection: Binding(get: { model.current?.background ?? "" },
                                                          set: { model.setSongBackground($0.isEmpty ? nil : BgTheme(rawValue: $0)) })) {
                            Text("跟預設").tag("")
                            ForEach(BgTheme.allCases) { Text($0.label).tag($0.rawValue) }
                        }
                    }
                }
                Section {
                    Toggle("音準評分", isOn: $model.scoring)
                } header: { Text("音準評分") } footer: {
                    Text("用 iPhone 的麥克風聽房間裡的歌聲（不錄音、不保存、不會播出來），比對原唱的音高；切到「伴唱」時才評分，每句唱完左上角跳分數，唱完一首有結算。")
                }
                Section {
                    Toggle("加進曲庫就分離人聲", isOn: $model.autoSeparate)
                    Toggle("分好自動對歌詞時間", isOn: $model.autoLyrics)
                    Toggle("用神經網路引擎分離（Core ML）", isOn: $model.useCoreML)
                } header: { Text("分離人聲") } footer: {
                    Text("第一次分離會下載約 175 MB 的模型，第一次對歌詞會下載約 230 MB 的 SenseVoice 模型（中英日韓粵）。歌詞不會上網找：可以在「歌詞」貼上歌詞，或交給配對的 Mac 找。")
                }
                Section("關於") {
                    Text("分離模型 htdemucs（Meta，MIT）；歌詞辨識 SenseVoice-Small（Alibaba Group FunAudioLLM／FunASR，FunASR Model License）經 sherpa-onnx（Apache-2.0）；ONNX Runtime（MIT）；Eigen（MPL-2.0）；demucs.onnx（MIT）；時間伸縮 Signalsmith Stretch（MIT）。")
                        .font(.caption).foregroundStyle(Theme.dim)
                    if let c = Bundle.main.object(forInfoDictionaryKey: "KaraokeCommit") as? String,
                       let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                        Text("版本 build \(v)（\(c)）").font(.caption).foregroundStyle(Theme.dim)
                    }
                }
            }
            .navigationTitle("設定")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("好") { dismiss() } } }
        }
    }
}
