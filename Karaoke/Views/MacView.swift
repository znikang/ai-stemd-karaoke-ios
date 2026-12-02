import SwiftUI

/// Pairing with StemDJ for Mac (code shown in its 手機連線 panel) and the Mac's library.
struct MacView: View {
    @ObservedObject var model: KaraokeModel
    @ObservedObject private var mac: MacClient
    @State private var pairing: MacService?
    @State private var code = ""
    @State private var query = ""

    init(model: KaraokeModel) {
        self.model = model
        _mac = ObservedObject(wrappedValue: model.mac)
    }

    var body: some View {
        List {
            Section {
                if let name = mac.pairedName {
                    HStack {
                        Image(systemName: "laptopcomputer")
                        Text(name)
                        Spacer()
                        Text(mac.pairedOnline ? "在線上" : "沒找到").foregroundStyle(mac.pairedOnline ? .green : Theme.dim)
                    }
                    Toggle("新加的歌交給 Mac 分離人聲", isOn: $model.useMac)
                    Button("取消配對", role: .destructive) { mac.forget() }
                } else {
                    Text("Mac 打開 StemDJ → 右上角「手機連線」看配對碼，在下面選那台 Mac 配對。Mac 分得比 iPhone 快也比較乾淨，也會幫忙找歌詞、對時間。")
                        .font(.callout).foregroundStyle(Theme.dim)
                }
            } header: { Text("已配對") }
            .listRowBackground(Theme.card)
            Section("同一個 Wi‑Fi 上的 Mac") {
                if mac.found.isEmpty {
                    HStack { ProgressView(); Text("尋找中…（Mac 要打開 StemDJ）").foregroundStyle(Theme.dim) }
                }
                ForEach(mac.found) { m in
                    Button { pairing = m; code = "" } label: {
                        HStack {
                            Text(m.name).foregroundStyle(Theme.text)
                            Spacer()
                            Text(m.name == mac.pairedName ? "已配對" : "配對").foregroundStyle(Theme.dim)
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
            if mac.pairedName != nil {
                Section {
                    if !mac.pairedOnline {
                        Text("Mac 不在線上（要開著 StemDJ、在同一個 Wi‑Fi）").foregroundStyle(Theme.dim)
                    }
                    if !model.macSongsStatus.isEmpty {
                        Text(model.macSongsStatus).font(.caption).foregroundStyle(Theme.dim)
                    }
                    if model.macSongs.count > 8 { TextField("搜尋", text: $query) }
                    let have = Set(model.songs.map(\.key))
                    ForEach(model.macSongs.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { s in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).lineLimit(1)
                                Text(info(s)).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            Spacer()
                            if let j = model.jobs.first(where: { $0.id == s.id && !$0.done }) {
                                Text("\(Int(j.progress * 100))%").monospacedDigit()
                            } else if have.contains(s.id) && model.store.isSeparated(s.id) {
                                Label("已在曲庫", systemImage: "checkmark").font(.caption).foregroundStyle(.green)
                            } else if s.done {
                                Button("下載") { model.downloadFromMac(s) }.buttonStyle(.borderedProminent).disabled(!mac.pairedOnline)
                            }
                        }
                        .frame(minHeight: 44)
                    }
                } header: {
                    HStack {
                        Text("Mac 曲庫")
                        Spacer()
                        Button("重新整理") { model.refreshMacSongs() }.font(.caption).disabled(!mac.pairedOnline)
                    }
                } footer: {
                    Text("Mac 上分好的歌，點「下載」只拿伴奏、人聲和歌詞，不用上傳。")
                }
                .listRowBackground(Theme.card)
                .onAppear { if mac.pairedOnline { model.refreshMacSongs() } }
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear { mac.startDiscovery() }
        .alert("配對 \(pairing?.name ?? "")", isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil } })) {
            TextField("4 位數配對碼", text: $code).keyboardType(.numberPad)
            Button("配對") {
                guard let m = pairing else { return }
                Task {
                    do { try await mac.pair(m, code: code) } catch { model.flash("配對失敗：\(error.localizedDescription)") }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("輸入 Mac 上「手機連線」顯示的配對碼")
        }
    }

    private func info(_ s: MacSong) -> String {
        var parts: [String] = []
        if s.duration > 0 { parts.append("\(Int(s.duration) / 60):\(String(format: "%02d", Int(s.duration) % 60))") }
        switch s.status {
        case "done": parts.append(s.lyrics == "ready" ? "分好了 · 有歌詞" : "分好了")
        case "separating": parts.append("Mac 分離中 \(Int(s.progress * 100))%")
        case "queued": parts.append("Mac 排隊中")
        case "failed": parts.append("分離失敗")
        default: break
        }
        return parts.joined(separator: " · ")
    }
}
