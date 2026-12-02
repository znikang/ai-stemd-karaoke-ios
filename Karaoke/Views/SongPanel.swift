import SwiftUI

/// 歌單 / 曲庫 / 處理中 / Mac.
struct SongPanel: View {
    @ObservedObject var model: KaraokeModel
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("歌單 \(model.queue.count)").tag(0)
                Text("曲庫").tag(1)
                Text(runningCount > 0 ? "處理中 \(runningCount)" : "處理中").tag(2)
                Text("Mac").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            switch tab {
            case 0: QueueList(model: model, goLibrary: { tab = 1 })
            case 1: LibraryList(model: model)
            case 2: JobsList(model: model)
            default: MacView(model: model)
            }
        }
        .background(Theme.bg)
    }

    private var runningCount: Int { model.jobs.filter { !$0.done }.count }
}

/// 歌單: the songs waiting, next first.
private struct QueueList: View {
    @ObservedObject var model: KaraokeModel
    var goLibrary: () -> Void

    var body: some View {
        List {
            if model.queue.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("歌單是空的").font(.headline)
                    Text("到「曲庫」點歌：沒在唱就馬上開始，唱著的時候會排到歌單裡。").font(.subheadline).foregroundStyle(Theme.dim)
                    Button("去曲庫點歌", action: goLibrary).buttonStyle(.bordered)
                }
                .listRowBackground(Theme.card)
            }
            ForEach(Array(model.queue.enumerated()), id: \.offset) { i, key in
                let song = model.songs.first { $0.key == key }
                HStack {
                    Text("\(i + 1)").font(.headline.monospacedDigit()).foregroundStyle(Theme.dim).frame(width: 28)
                    VStack(alignment: .leading) {
                        Text(song?.title ?? key).lineLimit(1)
                        if let s = song, !model.store.isSeparated(s.key) {
                            Text(model.isSeparating(s.key) ? "分離人聲中" : "還沒分離（放原曲）").font(.caption).foregroundStyle(Theme.dim)
                        }
                    }
                    Spacer()
                }
                .listRowBackground(Theme.card)
                .swipeActions {
                    Button("移除", role: .destructive) { model.removeFromQueue(at: i) }
                    if i > 0 { Button("上移") { model.moveUp(i) }.tint(Theme.glow2) }
                }
                .contextMenu {
                    Button("現在唱") { model.removeFromQueue(at: i); model.sing(key) }
                    if i > 0 { Button("插播（下一首）") { model.insertNext(key) } }
                    Button("移除", role: .destructive) { model.removeFromQueue(at: i) }
                }
            }
            .onMove { model.moveQueue(from: $0, to: $1) }
        }
        .scrollContentBackground(.hidden)
    }
}

/// 曲庫: every song added; tap = 點歌.
private struct LibraryList: View {
    @ObservedObject var model: KaraokeModel
    @State private var search = ""
    @State private var renaming: Song?
    @State private var newTitle = ""

    private var shown: [Song] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? model.songs : model.songs.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("搜尋歌名", text: $search).textFieldStyle(.roundedBorder)
                Button { model.showPicker = true } label: { Label("加歌", systemImage: "plus") }.buttonStyle(.borderedProminent)
            }
            .padding(.horizontal)
            .padding(.bottom, 6)
            List {
                if model.songs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("曲庫是空的").font(.headline)
                        Text("按「加歌」從「檔案」選音樂檔（MP3、M4A、WAV…），一次可以選好幾首。加進來就會自動分離人聲。")
                            .font(.subheadline).foregroundStyle(Theme.dim)
                    }
                    .listRowBackground(Theme.card)
                }
                ForEach(shown) { s in
                    Button { model.request(s.key) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).foregroundStyle(Theme.text).lineLimit(1)
                                Text(note(s)).font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
                            }
                            Spacer()
                            if model.current?.key == s.key { Image(systemName: "waveform").foregroundStyle(Theme.accent) }
                            else if model.queue.contains(s.key) { Image(systemName: "list.number").foregroundStyle(Theme.dim) }
                        }
                    }
                    .listRowBackground(Theme.card)
                    .swipeActions {
                        Button("刪除", role: .destructive) { model.delete(s.key) }
                        Button("插播") { model.insertNext(s.key) }.tint(Theme.accent)
                    }
                    .contextMenu {
                        Button("現在唱") { model.sing(s.key) }
                        Button("點歌（排到歌單）") { model.request(s.key) }
                        Button("插播（下一首）") { model.insertNext(s.key) }
                        if !model.store.isSeparated(s.key) && !model.isSeparating(s.key) {
                            Button("分離人聲") { model.separate(s.key) }
                        }
                        Button("對歌詞時間") { model.timeLyrics(s.key) }
                        Button("改歌名") { newTitle = s.title; renaming = s }
                        Button("刪除", role: .destructive) { model.delete(s.key) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .alert("改歌名", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("歌名", text: $newTitle)
            Button("好") { if let s = renaming { model.rename(s.key, newTitle) }; renaming = nil }
            Button("取消", role: .cancel) { renaming = nil }
        }
    }

    private func note(_ s: Song) -> String {
        var parts: [String] = []
        if model.store.isSeparated(s.key) {
            parts.append(s.engine == "mac" ? "Mac 分離" : "已分離")
        } else {
            parts.append(model.isSeparating(s.key) ? "分離人聲中" : "原曲")
        }
        if let l = model.lyricsOf(s.key) { parts.append(l.hasSync ? "有歌詞" : "歌詞未對時間") }
        if let b = s.best { parts.append("最高 \(b) 分") }
        if let k = s.keyShift, k != 0 { parts.append("Key \(k > 0 ? "+" : "")\(k)") }
        return parts.joined(separator: " · ")
    }
}

/// 處理中: separations and lyrics timing, with stop.
private struct JobsList: View {
    @ObservedObject var model: KaraokeModel

    var body: some View {
        List {
            if model.jobs.isEmpty {
                Text("沒有歌在處理。加進曲庫的歌會自動分離人聲，分好再聽人聲對歌詞時間。")
                    .font(.subheadline).foregroundStyle(Theme.dim).listRowBackground(Theme.card)
            }
            ForEach(model.jobs) { j in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(j.title).lineLimit(1)
                        Spacer()
                        if !j.done && !j.id.hasPrefix("lyrics-") {
                            Button("停止") { model.stopSeparation(j.id) }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                    Text(j.error.map { "\(j.stage)：\($0)" } ?? j.stage).font(.caption).foregroundStyle(j.error == nil ? Theme.dim : .red)
                    if !j.done { ProgressView(value: max(0, min(1, j.progress))) }
                }
                .listRowBackground(Theme.card)
            }
            if model.jobs.contains(where: \.done) {
                Button("清除已完成") { model.clearDoneJobs() }.listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
    }
}
