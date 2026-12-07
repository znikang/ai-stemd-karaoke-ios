import AVFoundation
import Foundation
import SwiftUI
import UIKit

/// A song being separated or timed: what the 處理中 list shows.
struct Job: Identifiable, Equatable {
    var id: String  // song key
    var title: String
    var stage: String
    var progress: Double
    var done = false
    var error: String?
}

enum PlayStatus: Equatable { case empty, loading, ready, error(String) }

/// The whole app: 曲庫, 歌單, the one deck that plays, separation (iPhone or Mac),
/// lyrics (SenseVoice on the vocals; nothing is looked up on the internet) and 音準評分.
@MainActor
final class KaraokeModel: ObservableObject {
    /// The one model: the app's window and the TV's scene (ExternalDisplay) share it.
    static let shared = KaraokeModel()

    // MARK: published state

    @Published private(set) var songs: [Song] = []
    @Published private(set) var queue: [String] = []
    @Published private(set) var jobs: [Job] = []

    @Published private(set) var current: Song?
    @Published private(set) var status: PlayStatus = .empty
    @Published private(set) var position: Double = 0     // heard position (output latency taken off)
    @Published private(set) var duration: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var level: Float = 0
    /// The vocals are a stem of their own (separated): 原唱／伴唱 work.
    @Published private(set) var separated = false
    @Published private(set) var vocalsOn = true
    @Published private(set) var guide: Float = 0       // 導唱: the vocals' level while 伴唱
    @Published private(set) var keyShift = 0           // 升降 Key, semitones
    @Published private(set) var tempo: Float = 1
    @Published private(set) var lyrics: SongLyrics?
    @Published private(set) var lyricsStatus = ""
    @Published private(set) var vocal: [Bool]?          // singing per 0.1 s
    @Published private(set) var pitch: [Int16]?         // the original's pitch per 20 ms
    @Published private(set) var pitchRange: (Float, Float)?  // its notes' range (the lane)
    @Published private(set) var beats: BeatFile?
    @Published private(set) var score: ScoreView?
    @Published private(set) var scoreResult: ScoreResult?
    @Published private(set) var lyricsBusy = Set<String>()
    @Published var message: String?

    var title: String { current?.title ?? "" }

    // MARK: settings

    @Published var autoSeparate = UserDefaults.standard.object(forKey: "autoSeparate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSeparate, forKey: "autoSeparate") }
    }
    /// Separate on the paired Mac instead of this iPhone.
    @Published var useMac = UserDefaults.standard.bool(forKey: "useMac") {
        didSet { UserDefaults.standard.set(useMac, forKey: "useMac") }
    }
    @Published var useCoreML = UserDefaults.standard.object(forKey: "useCoreML") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useCoreML, forKey: "useCoreML") }
    }
    @Published var autoLyrics = UserDefaults.standard.object(forKey: "autoLyrics") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoLyrics, forKey: "autoLyrics") }
    }
    @Published var scoring = UserDefaults.standard.bool(forKey: "scoring") {
        didSet { UserDefaults.standard.set(scoring, forKey: "scoring"); if !scoring { stopMic() } }
    }
    @Published var subtitleScale = UserDefaults.standard.object(forKey: "subtitleScale") as? Double ?? 1 {
        didSet { UserDefaults.standard.set(subtitleScale, forKey: "subtitleScale") }
    }
    @Published var subtitleTheme = UserDefaults.standard.integer(forKey: "subtitleTheme") {
        didSet { UserDefaults.standard.set(subtitleTheme, forKey: "subtitleTheme") }
    }
    @Published var defaultBackground = BgTheme(rawValue: UserDefaults.standard.string(forKey: "background") ?? "") ?? .auto {
        didSet { UserDefaults.standard.set(defaultBackground.rawValue, forKey: "background") }
    }
    /// 換背景 presses (輪播 jumps on).
    @Published private(set) var bgSkip = 0

    var background: BgTheme { current?.background.flatMap(BgTheme.init(rawValue:)) ?? defaultBackground }

    // MARK: parts

    let audio = AudioEngine()
    let store = SongStore()
    let mac = MacClient()
    let local = LocalSeparator()
    let lyricsService = LyricsService()
    private var h: OpaquePointer { audio.handle }
    private var timer: Timer?
    private lazy var nowPlaying = NowPlaying(self)
    private var tick = 0
    private var loadSeq = 0
    private var fadeTask: Task<Void, Never>?
    private var vocalGain: Float = 1

    // 音準評分
    private var scorer: PitchScorer?
    private lazy var mic = PitchMic { [weak self] host, midi, rms in self?.micFrame(host, midi, rms) }
    /// Song position as last polled, when (host time), how fast it moves: the mic frames' song time.
    private let posClock = PosClock()

    private init() {
        store.installDemoIfNeeded()
        songs = store.list()
        queue = (UserDefaults.standard.stringArray(forKey: "queue") ?? []).filter { k in songs.contains { $0.key == k } }
        mac.startDiscovery()
        sdj_set_keylock(h, 0, true)  // 速度 keeps the pitch
        // Songs added but not separated (the app was closed meanwhile): on again.
        if autoSeparate { for s in songs where !store.isSeparated(s.key) { separate(s.key) } }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        // CI screenshots (.github/workflows/ios-screens.yml): sing the made-up song.
        let args = ProcessInfo.processInfo.arguments
        // -demoAt <s>: where; -demoPaused: stay there (App Store shots); -demoBg <theme>.
        if args.contains("-demoSing"), let k = songs.first?.key {
            func value(_ flag: String) -> String? {
                args.firstIndex(of: flag).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
            }
            if args.contains("-demoFire") { defaultBackground = .fire }
            if let b = value("-demoBg").flatMap(BgTheme.init(rawValue:)) { defaultBackground = b }
            sing(k, at: value("-demoAt").flatMap(Double.init) ?? 18, play: !args.contains("-demoPaused"))
        }
    }

    func flash(_ m: String) { message = m }

    // MARK: - playback poll

    private func poll() {
        tick += 1
        var buf = [Float](repeating: 0, count: 9)
        sdj_deck_state(h, 0, &buf)
        if buf[4] > 0.5 {
            let wasPlaying = playing
            let latency = audio.latency * Double(tempo)
            let pos = max(0, Double(buf[0]) - (buf[2] > 0.5 ? latency : 0))
            if abs(pos - position) > 0.001 { position = pos }
            if duration != Double(buf[1]) { duration = Double(buf[1]) }
            let p = buf[2] > 0.5
            if p != playing { playing = p }
            level = level * 0.6 + min(1, buf[3]) * 0.4
            posClock.set(pos: Float(pos), host: mach_absolute_time(), rate: p ? tempo : 0)
            // The engine stops by itself at the end of the song: the next one.
            if wasPlaying && !p && status == .ready && duration > 0 && Double(buf[0]) >= duration - 0.5 {
                finishScore()
                next()
            }
        }
        if tick % 2 == 0 { pollScoring() }
        if tick % 10 == 0 { nowPlaying.update() }
        if tick % 30 == 0 { sdj_collect_garbage(h) }
        let keepAwake = playing
        if UIApplication.shared.isIdleTimerDisabled != keepAwake { UIApplication.shared.isIdleTimerDisabled = keepAwake }
    }

    // MARK: - 曲庫

    func refreshSongs() { songs = store.list() }

    /// Where the file picker's result goes (one .fileImporter for the app).
    @Published var showPicker = false

    /// Songs picked in Files: kept as they are, added to the 曲庫 and (設定) separated.
    func add(_ urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // One copy, straight into the song's folder (no temporary copy first).
            guard let key = SongStore.fileKey(url) else {
                flash("讀不了「\(url.lastPathComponent)」")
                continue
            }
            if songs.contains(where: { $0.key == key }) { continue }
            do { try store.keepSource(url, key) } catch {
                flash("存不了「\(url.lastPathComponent)」：\(error.localizedDescription)")
                continue
            }
            store.save(Song(key: key, title: Self.cleanTitle(url.deletingPathExtension().lastPathComponent)))
            if autoSeparate { separate(key) }
        }
        refreshSongs()
    }

    /// A file name -> a song title: YouTube / MV noise taken off.
    static func cleanTitle(_ name: String) -> String {
        var t = name.replacingOccurrences(of: "_", with: " ")
        let noise = ["(Official Music Video)", "(Official Video)", "(Official MV)", "(MV)", "[MV]", "(Lyric Video)",
                     "(Lyrics)", "[Official Video]", "Official Music Video", "Official MV", "官方MV", "官方 MV", "MV"]
        for n in noise { t = t.replacingOccurrences(of: n, with: "", options: .caseInsensitive) }
        t = t.replacingOccurrences(of: "【[^】]*】", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " -_|・")).isEmpty ? name : t.trimmingCharacters(in: CharacterSet(charactersIn: " -_|・"))
    }

    func rename(_ key: String, _ title: String) {
        guard var s = store.song(key), !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        s.title = title.trimmingCharacters(in: .whitespaces)
        store.save(s)
        if current?.key == key { current = s }
        refreshSongs()
    }

    func delete(_ key: String) {
        stopSeparation(key)
        if current?.key == key { stop() }
        queue.removeAll { $0 == key }
        saveQueue()
        store.delete(key)
        jobs.removeAll { $0.id == key }
        refreshSongs()
    }

    // MARK: - 歌單

    private func saveQueue() { UserDefaults.standard.set(queue, forKey: "queue") }

    /// 點歌: nothing on -> sing it now; else to the end of the 歌單.
    func request(_ key: String) {
        if current == nil { sing(key); return }
        queue.append(key)
        saveQueue()
    }

    /// 插播: next after this one.
    func insertNext(_ key: String) {
        queue.removeAll { $0 == key }
        queue.insert(key, at: 0)
        saveQueue()
    }

    func removeFromQueue(at i: Int) {
        guard queue.indices.contains(i) else { return }
        queue.remove(at: i)
        saveQueue()
    }

    func moveUp(_ i: Int) {
        guard i > 0 && i < queue.count else { return }
        queue.swapAt(i, i - 1)
        saveQueue()
    }

    func moveQueue(from: IndexSet, to: Int) {
        queue.move(fromOffsets: from, toOffset: to)
        saveQueue()
    }

    /// 下一首 (also at the end of a song): the 歌單's first, or stop.
    func next() {
        if queue.isEmpty { stop(); return }
        let k = queue.removeFirst()
        saveQueue()
        sing(k)
        sdj_set_playing(h, 0, true)
    }

    func stop() {
        sdj_set_playing(h, 0, false)
        stopMic()
        current = nil
        status = .empty
        lyrics = nil
        lyricsStatus = ""
        vocal = nil
        pitch = nil
        scorer = nil
        score = nil
        beats = nil
        separated = false
        position = 0
        duration = 0
    }

    // MARK: - the song on now

    /// Loads `key` and starts it (its parts when separated, else the original).
    func sing(_ key: String, at: Double? = nil, play: Bool = true) {
        guard let song = store.song(key) else { return }
        loadSeq += 1
        let seq = loadSeq
        let resume = at != nil && current?.key == key
        if !resume {
            sdj_set_playing(h, 0, false)
            stopMic()
            current = song
            status = .loading
            lyrics = (try? Data(contentsOf: store.file(key, "lyrics.json"))).flatMap { try? JSONDecoder().decode(SongLyrics.self, from: $0) }
            lyricsStatus = lyricsBusy.contains(key) ? lyricsStatus : ""
            vocal = nil
            pitch = nil
            pitchRange = nil
            scorer = nil
            score = nil
            scoreResult = nil
            beats = store.cachedBeats(key)
            keyShift = song.keyShift ?? 0
            guide = song.guide ?? 0
            vocalsOn = true
            position = 0
        }
        let store = self.store
        let handle = h
        let parts = store.isSeparated(key) ? [store.part(key, "instrumental")!, store.part(key, "vocals")!] : []
        let files = parts.isEmpty ? [store.sourceURL(key)].compactMap { $0 } : parts
        guard !files.isEmpty else { status = .error("找不到這首的音檔"); return }
        let t0 = Date()
        Task.detached(priority: .userInitiated) {
            var err: String?
            var vocals: Stereo?
            var mix: Stereo?
            if let t = sdj_track_new(Int32(files.count), 44_100) {
                do {
                    for (i, u) in files.enumerated() {
                        let a = try Stereo.decode(u)
                        a.left.withUnsafeBufferPointer { l in
                            a.right.withUnsafeBufferPointer { r in sdj_track_set(t, Int32(i), l.baseAddress, r.baseAddress, Int64(a.count)) }
                        }
                        if files.count == 2 && i == 1 { vocals = a } else if i == 0 { mix = a }
                    }
                    err = sdj_track_load(handle, 0, t).map { String(cString: $0) }
                } catch {
                    sdj_track_free(t)
                    err = error.localizedDescription
                }
            } else {
                err = "記憶體不足"
            }
            let loadError = err
            await MainActor.run { [weak self] in
                guard let self, self.loadSeq == seq else { return }
                if let loadError { self.status = .error(loadError); return }
                self.separated = files.count == 2
                self.vocalGain = self.vocalsOn ? 1 : self.guide
                sdj_set_stem_gain(handle, 0, 1, self.separated ? self.vocalGain : 1)
                sdj_set_stem_gain(handle, 0, 0, 1)
                sdj_set_transpose(handle, 0, Float(self.keyShift))
                sdj_set_rate(handle, 0, self.tempo)
                if let at {
                    let elapsed = play ? Date().timeIntervalSince(t0) * Double(self.tempo) : 0
                    sdj_seek(handle, 0, at + elapsed)
                }
                if play { sdj_set_playing(handle, 0, true) }
                self.status = .ready
            }
            // The song's beats, where the singing is and the original's pitch (cached after once).
            let beats = store.cachedBeats(key) ?? mix.flatMap { store.analyzeBeats(key, $0) }
            mix = nil
            let act = VocalActivity.load(store.file(key, "vocal.act"), vocals: vocals)
            let ref = RefPitch.load(store.file(key, "vocal.pitch"), vocals: vocals)
            await MainActor.run { [weak self] in
                guard let self, self.loadSeq == seq else { return }
                self.beats = beats
                self.vocal = act
                if let ref, !ref.isEmpty {
                    self.pitch = ref
                    self.pitchRange = RefPitch.range(ref)
                    self.scorer = PitchScorer(ref)
                }
            }
        }
    }

    func togglePlay() {
        guard status == .ready else { return }
        sdj_set_playing(h, 0, !playing)
    }

    func seek(to s: Double) { sdj_seek(h, 0, max(0, min(duration, s))) }

    /// 原唱 (the singer on) / 伴唱 (off, or the 導唱 level), faded over ~0.3 s.
    func setVocals(_ on: Bool) {
        guard separated else {
            flash(jobs.contains { $0.id == current?.key && !$0.done } ? "人聲還在分離中，分好就能切換" : "這首還沒分離人聲")
            return
        }
        vocalsOn = on
        fade(to: on ? 1 : guide)
    }

    func setGuide(_ g: Float) {
        guide = g
        if !vocalsOn { fade(to: g, quick: true) }
        remember { $0.guide = g }
    }

    func setKey(_ k: Int) {
        keyShift = max(-6, min(6, k))
        sdj_set_transpose(h, 0, Float(keyShift))
        remember { $0.keyShift = self.keyShift }
    }

    func setTempo(_ t: Float) {
        tempo = max(0.8, min(1.2, t))
        sdj_set_rate(h, 0, tempo)
    }

    private func remember(_ f: (inout Song) -> Void) {
        guard let k = current?.key, var s = store.song(k) else { return }
        f(&s)
        store.save(s)
        current = s
    }

    private func fade(to target: Float, quick: Bool = false) {
        fadeTask?.cancel()
        let from = vocalGain
        let steps = quick ? 3 : 10
        let h = self.h
        fadeTask = Task { @MainActor in
            for i in 1...steps {
                if Task.isCancelled { return }
                let g = from + (target - from) * Float(i) / Float(steps)
                self.vocalGain = g
                sdj_set_stem_gain(h, 0, 1, g)
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
    }

    // MARK: - 背景

    func setSongBackground(_ t: BgTheme?) { remember { $0.background = t?.rawValue } }

    /// 換背景: 輪播 jumps on; a fixed theme becomes the next one (for this song).
    func nextBackground() {
        if background == .auto { bgSkip += 1; return }
        let fixed = BgTheme.allCases.filter { $0 != .auto }
        let i = fixed.firstIndex(of: background) ?? 0
        setSongBackground(fixed[(i + 1) % fixed.count])
    }

    // MARK: - separation (iPhone or Mac)

    private var localQueue: [String] = []
    private var localCurrent: String?
    private var stopping: Set<String> = []
    private var macTasks: [String: Task<Void, Never>] = [:]
    private var macJobIds: [String: String] = [:]

    private func setJob(_ j: Job) {
        if let i = jobs.firstIndex(where: { $0.id == j.id }) { jobs[i] = j } else { jobs.insert(j, at: 0) }
    }

    func clearDoneJobs() { jobs.removeAll { $0.done } }

    func isSeparating(_ key: String) -> Bool { localQueue.contains(key) || localCurrent == key || macTasks[key] != nil }

    func separate(_ key: String) {
        guard !isSeparating(key), !store.isSeparated(key), let song = store.song(key), let src = store.sourceURL(key) else { return }
        if useMac && mac.pairedName != nil {
            separateOnMac(key, title: song.title, file: src)
        } else {
            setJob(Job(id: key, title: song.title, stage: localCurrent == nil ? "準備" : "排隊中", progress: 0))
            localQueue.append(key)
            runLocalQueue()
        }
    }

    private func runLocalQueue() {
        guard localCurrent == nil, !localQueue.isEmpty else { return }
        let key = localQueue.removeFirst()
        guard let song = store.song(key), let src = store.sourceURL(key) else { runLocalQueue(); return }
        localCurrent = key
        let title = song.title
        let sep = local
        let store = self.store
        let coreML = useCoreML
        Task {
            do {
                if !sep.modelReady {
                    try await sep.downloadModel { p in
                        Task { @MainActor in self.setJob(Job(id: key, title: title, stage: "第一次：下載分離模型", progress: p)) }
                    }
                }
                let t0 = Date()
                // Separated in memory, the two parts straight to AAC: no stem files in between.
                try await Task.detached(priority: .userInitiated) {
                    let (inst, voc) = try sep.separateParts(file: src, useCoreML: coreML) { stage, p in
                        Task { @MainActor in self.setJob(Job(id: key, title: title, stage: stage, progress: p)) }
                    }
                    Task { @MainActor in self.setJob(Job(id: key, title: title, stage: "存成伴奏和人聲（AAC）", progress: 1)) }
                    try store.saveParts(key, inst: inst, voc: voc)
                    // While the vocals are in memory: where the singing is, and its pitch (評分).
                    _ = VocalActivity.load(store.file(key, "vocal.act"), vocals: voc)
                    _ = RefPitch.load(store.file(key, "vocal.pitch"), vocals: voc)
                    if store.cachedBeats(key) == nil { _ = store.analyzeBeats(key, inst) }
                }.value
                if localQueue.isEmpty { await Task.detached { sep.unload() }.value }  // memory back before SenseVoice
                var s = store.song(key) ?? song
                s.engine = "iphone"
                store.save(s)
                let secs = Int(Date().timeIntervalSince(t0))
                setJob(Job(id: key, title: title, stage: "完成（\(secs / 60):\(String(format: "%02d", secs % 60))）", progress: 1, done: true))
                separatedNow(key)
            } catch {
                if stopping.remove(key) != nil {
                    setJob(Job(id: key, title: title, stage: "已停止", progress: 0, done: true))
                } else {
                    setJob(Job(id: key, title: title, stage: "失敗", progress: 0, done: true, error: error.localizedDescription))
                }
            }
            localCurrent = nil
            runLocalQueue()
        }
    }

    private func separateOnMac(_ key: String, title: String, file: URL) {
        setJob(Job(id: key, title: title, stage: "準備上傳", progress: 0))
        let store = self.store
        let outDir = store.dir(key).appendingPathComponent("mac", isDirectory: true)
        macTasks[key] = Task {
            defer { if !Task.isCancelled { macTasks[key] = nil; macJobIds[key] = nil } }
            do {
                let (id, parts) = try await mac.separate(file: file, title: title, outDir: outDir,
                                                         onJobId: { self.macJobIds[key] = $0 }) { stage, p in
                    guard self.macTasks[key] != nil else { return }
                    self.setJob(Job(id: key, title: title, stage: stage, progress: p))
                }
                setJob(Job(id: key, title: title, stage: "存成伴奏和人聲", progress: 1))
                try await Task.detached(priority: .userInitiated) {
                    switch parts {
                    case .karaoke(let i, let v): try store.keepParts(key, instrumental: i, vocals: v)
                    case .stems(let files, let v): try store.makeParts(key, stems: files, vocals: v)
                    }
                    try? FileManager.default.removeItem(at: outDir)
                }.value
                var s = store.song(key) ?? Song(key: key, title: title)
                s.engine = "mac"
                s.macId = id
                store.save(s)
                setJob(Job(id: key, title: title, stage: "完成（Mac）", progress: 1, done: true))
                separatedNow(key, macId: id)
            } catch {
                if Task.isCancelled { return }
                try? FileManager.default.removeItem(at: outDir)
                setJob(Job(id: key, title: title, stage: "失敗", progress: 0, done: true, error: error.localizedDescription))
            }
        }
    }

    func stopSeparation(_ key: String) {
        let title = jobs.first { $0.id == key }?.title ?? ""
        if let i = localQueue.firstIndex(of: key) {
            localQueue.remove(at: i)
            setJob(Job(id: key, title: title, stage: "已停止", progress: 0, done: true))
        } else if localCurrent == key {
            stopping.insert(key)
            local.cancel()
        } else if let t = macTasks.removeValue(forKey: key) {
            t.cancel()
            if let id = macJobIds.removeValue(forKey: key) { Task { try? await mac.cancelJob(id: id) } }
            setJob(Job(id: key, title: title, stage: "已停止", progress: 0, done: true))
        }
    }

    /// A song's two parts are ready: the song on now switches to them at the same place;
    /// then its lyrics are timed (the Mac's, or SenseVoice here).
    private func separatedNow(_ key: String, macId: String? = nil) {
        refreshSongs()
        if current?.key == key && !separated {
            sing(key, at: position, play: playing)
        }
        if let macId {
            pollMacLyrics(key: key, macId: macId)
        } else if autoLyrics {
            timeLyrics(key)
        }
    }

    // MARK: - the Mac's library (download without uploading)

    @Published private(set) var macSongs: [MacSong] = []
    @Published private(set) var macSongsStatus = ""

    func refreshMacSongs() {
        macSongsStatus = "讀取 Mac 曲庫…"
        Task {
            do {
                macSongs = try await mac.listSongs()
                macSongsStatus = macSongs.isEmpty ? "Mac 的曲庫是空的" : ""
            } catch {
                macSongsStatus = "讀不到 Mac 曲庫：\(error.localizedDescription)"
            }
        }
    }

    func downloadFromMac(_ s: MacSong) {
        let key = s.id
        setJob(Job(id: key, title: s.title, stage: "準備下載", progress: 0))
        let store = self.store
        let outDir = store.dir(key).appendingPathComponent("mac", isDirectory: true)
        Task {
            do {
                let parts = try await mac.download(id: s.id, outDir: outDir) { stage, p in
                    self.setJob(Job(id: key, title: s.title, stage: stage, progress: p))
                }
                try await Task.detached(priority: .userInitiated) {
                    switch parts {
                    case .karaoke(let i, let v): try store.keepParts(key, instrumental: i, vocals: v)
                    case .stems(let files, let v): try store.makeParts(key, stems: files, vocals: v)
                    }
                    try? FileManager.default.removeItem(at: outDir)
                    // The original to play is the instrumental + vocals; keep the instrumental as the source too.
                }.value
                var song = store.song(key) ?? Song(key: key, title: s.title)
                song.engine = "mac"
                song.macId = s.id
                store.save(song)
                setJob(Job(id: key, title: s.title, stage: "已下載到曲庫", progress: 1, done: true))
                refreshSongs()
                pollMacLyrics(key: key, macId: s.id)
            } catch {
                setJob(Job(id: key, title: s.title, stage: "失敗", progress: 0, done: true, error: error.localizedDescription))
            }
        }
    }

    // MARK: - lyrics

    private func setLyricsStatus(_ key: String, _ s: String) {
        if current?.key == key { lyricsStatus = s }
    }

    func saveLyrics(_ key: String, _ l: SongLyrics) {
        try? JSONEncoder().encode(l).write(to: store.file(key, "lyrics.json"))
        if current?.key == key {
            lyrics = l
            lyricsStatus = ""
        }
    }

    func lyricsOf(_ key: String) -> SongLyrics? {
        (try? Data(contentsOf: store.file(key, "lyrics.json"))).flatMap { try? JSONDecoder().decode(SongLyrics.self, from: $0) }
    }

    /// Times the lyrics to this recording with SenseVoice on the vocals (the original if
    /// not separated): lyrics already there (pasted, or from the Mac) are aligned; with
    /// none, what is sung is written down.
    func timeLyrics(_ key: String) {
        guard !lyricsBusy.contains(key), let song = store.song(key),
              let audio = store.part(key, "vocals") ?? store.sourceURL(key) else { return }
        lyricsBusy.insert(key)
        let existing = lyricsOf(key)
        let service = lyricsService
        setJob(Job(id: "lyrics-" + key, title: song.title, stage: "對歌詞時間", progress: 0))
        setLyricsStatus(key, "對歌詞時間中…")
        Task {
            let status: (String) -> Void = { s in
                Task { @MainActor in
                    self.setLyricsStatus(key, s)
                    self.setJob(Job(id: "lyrics-" + key, title: song.title, stage: s, progress: Self.percent(s)))
                }
            }
            var result: SongLyrics?
            if let c = existing, !c.lines.isEmpty, c.source != "whisper" {
                result = await Task.detached { await service.align(c, audio: audio, status: status) }.value
                if result == nil { status("這份歌詞和唱的對不上，改用聽寫") }
            }
            if result == nil {
                result = await Task.detached { await service.makeLyrics(title: song.title, audio: audio, status: status) }.value
            }
            lyricsBusy.remove(key)
            if let r = result {
                saveLyrics(key, r)
                setJob(Job(id: "lyrics-" + key, title: song.title, stage: "歌詞好了", progress: 1, done: true))
                if r.source == "whisper" {
                    flash("歌詞是聽人聲寫出來的，可能不準確；可以在「歌詞」貼上正確的歌詞")
                }
            } else {
                setLyricsStatus(key, existing == nil ? "人聲聽不出字" : "")
                setJob(Job(id: "lyrics-" + key, title: song.title, stage: "聽不出字", progress: 0, done: true))
            }
        }
    }

    /// "聽寫人聲（SenseVoice）42%" -> 0.42.
    nonisolated static func percent(_ s: String) -> Double {
        guard let r = s.range(of: "[0-9]+%", options: .regularExpression) else { return 0 }
        return (Double(s[r].dropLast()) ?? 0) / 100
    }

    /// 貼上歌詞: plain text, one line per line, timed to the vocals.
    func pasteLyrics(_ text: String, for key: String) {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return }
        let l = SongLyrics(source: "pasted", trackName: store.song(key)?.title ?? "", lines: lines.map { LyricLine(t: 0, text: $0) })
        saveLyrics(key, l)
        timeLyrics(key)
    }

    func shiftLyrics(_ ms: Int) {
        guard let k = current?.key, var l = lyrics else { return }
        l.offsetMs = (l.offsetMs ?? 0) + ms
        saveLyrics(k, l)
    }

    /// 「這行從現在開始」.
    func anchorLyric(_ i: Int) {
        guard let k = current?.key, let l = lyrics, l.lines.indices.contains(i) else { return }
        saveLyrics(k, l.withAnchor(i, at: Int(position * 1000)))
    }

    func clearTiming() {
        guard let k = current?.key, var l = lyrics else { return }
        l.anchors = nil
        l.offsetMs = nil
        saveLyrics(k, l)
    }

    /// The Mac's lyrics for a song it separated (it looks them up and times them there).
    private func pollMacLyrics(key: String, macId: String) {
        setLyricsStatus(key, "等 Mac 的歌詞…")
        Task {
            let deadline = Date().addingTimeInterval(20 * 60)
            while Date() < deadline {
                switch await mac.lyrics(macId) {
                case .ready(let data):
                    guard var l = try? JSONDecoder().decode(SongLyrics.self, from: data) else { return }
                    l.aligner = "mac"
                    saveLyrics(key, l)
                    return
                case .pending:
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                case .none, .offline:
                    setLyricsStatus(key, "")
                    if autoLyrics { timeLyrics(key) }
                    return
                }
            }
        }
    }

    // MARK: - 音準評分

    var scoringActive: Bool { scoring && scorer != nil && separated }

    nonisolated private func micFrame(_ host: UInt64, _ midi: Float, _ rms: Float) {
        guard let sc = scorerForMic, let pos = posClock.position(at: host) else { return }
        sc.feed(pos: pos, midi: midi, rms: rms, key: keyForMic)
    }

    // Read from the mic's thread (set on the main actor).
    nonisolated(unsafe) private var scorerForMic: PitchScorer?
    nonisolated(unsafe) private var keyForMic = 0

    private func pollScoring() {
        let foreground = UIApplication.shared.applicationState == .active
        let want = scoringActive && playing && !vocalsOn && foreground
        scorerForMic = want ? scorer : nil
        keyForMic = keyShift
        if want && !mic.isRunning {
            if PitchMic.permission == .undetermined {
                Task { _ = await PitchMic.requestPermission() }
            } else if PitchMic.permission == .granted {
                audio.setRecording(true)
                if !mic.start() { audio.setRecording(false) }
            }
        } else if !want && mic.isRunning {
            stopMic()
        }
        if scoring, let sc = scorer {
            let v = sc.view(active: !vocalsOn)
            if v != score { score = v }
        }
    }

    private func stopMic() {
        scorerForMic = nil
        if mic.isRunning { mic.stop() }
        audio.setRecording(false)
    }

    /// The song played to the end: its score, if enough was sung along (best kept per song).
    private func finishScore() {
        stopMic()
        guard scoring, let sc = scorer, sc.complete(), let k = current?.key else { return }
        let s = sc.score()
        let best = current?.best ?? -1
        if s > best { remember { $0.best = s } }
        let result = ScoreResult(title: title, score: s, best: best >= 0 && s > best)
        scoreResult = result
        Task {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if self.scoreResult == result { self.scoreResult = nil }
        }
        _ = k
    }
}

/// The song position at a host time, for the mic's frames (another thread).
final class PosClock: @unchecked Sendable {
    private let lock = NSLock()
    private var pos: Float = 0
    private var host: UInt64 = 0
    private var rate: Float = 0

    func set(pos: Float, host: UInt64, rate: Float) {
        lock.lock(); defer { lock.unlock() }
        self.pos = pos; self.host = host; self.rate = rate
    }

    func position(at t: UInt64) -> Float? {
        lock.lock(); defer { lock.unlock() }
        guard rate > 0, host > 0 else { return nil }
        let dt = t >= host ? AVAudioTime.seconds(forHostTime: t - host) : -AVAudioTime.seconds(forHostTime: host - t)
        return pos + Float(dt) * rate
    }
}
