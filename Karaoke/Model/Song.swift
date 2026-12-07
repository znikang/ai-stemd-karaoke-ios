import AVFoundation
import CryptoKit
import Foundation

/// A song in the 曲庫: Documents/Songs/<key>/
///   song.json            this struct
///   source.<ext>         the file as added (plays before separation)
///   instrumental.m4a     伴奏 (every stem but the vocals), AAC
///   vocals.m4a           人聲, AAC
///   lyrics.json          SongLyrics
///   vocal.act            singing per 0.1 s (VocalActivity), cached
///   vocal.pitch          the original singer's pitch per 20 ms (RefPitch), cached
///   beats.json           beats of the song (BeatTracker), cached
/// The key is the file's hash (SHA-256 of the first MB + size), the same as the Mac's
/// job id, so a song is never in the library twice.
struct Song: Codable, Identifiable, Equatable {
    var key: String
    var title: String
    var addedAt = Date()
    /// "iphone" (htdemucs here) or "mac"; nil = not separated yet.
    var engine: String?
    /// Job id on the Mac (its lyrics).
    var macId: String?
    /// 升降 Key and 導唱 remembered per song.
    var keyShift: Int?
    var guide: Float?
    /// 背景 chosen for this song (BgTheme raw value); nil = the default.
    var background: String?
    /// Best 音準評分.
    var best: Int?
    var id: String { key }
}

struct BeatFile: Codable {
    var bpm: Double
    var downbeat: Int
    var beats: [Double]
}

/// Songs on disk.
final class SongStore: @unchecked Sendable {
    let root: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = docs.appendingPathComponent("Songs", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func dir(_ key: String) -> URL { root.appendingPathComponent(key, isDirectory: true) }
    func file(_ key: String, _ name: String) -> URL { dir(key).appendingPathComponent(name) }

    // MARK: songs

    func list() -> [Song] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent("song.json")) else { return nil }
            return try? JSONDecoder().decode(Song.self, from: data)
        }.sorted { $0.addedAt > $1.addedAt }
    }

    func song(_ key: String) -> Song? {
        (try? Data(contentsOf: file(key, "song.json"))).flatMap { try? JSONDecoder().decode(Song.self, from: $0) }
    }

    func save(_ s: Song) {
        try? FileManager.default.createDirectory(at: dir(s.key), withIntermediateDirectories: true)
        try? JSONEncoder().encode(s).write(to: file(s.key, "song.json"))
    }

    func delete(_ key: String) { try? FileManager.default.removeItem(at: dir(key)) }

    /// The built-in demo song (Demo/ in the app, scripts/make_demo_song.py: written for this
    /// app and synthesized, so no rights issues), put in the library once, on the first
    /// launch: something to sing at once, without a song or the separation model.
    /// Deleted by the user: not put back.
    static let demoKey = "demo-fire-karaoke"
    func installDemoIfNeeded() {
        let flag = "demoInstalled"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        guard let inst = Bundle.main.url(forResource: "demo_instrumental", withExtension: "m4a"),
              let voc = Bundle.main.url(forResource: "demo_vocals", withExtension: "m4a"),
              let lyr = Bundle.main.url(forResource: "demo_lyrics", withExtension: "json") else { return }
        let key = Self.demoKey
        do {
            try FileManager.default.createDirectory(at: dir(key), withIntermediateDirectories: true)
            for (from, name) in [(inst, "instrumental.m4a"), (voc, "vocals.m4a"), (lyr, "lyrics.json")] {
                try? FileManager.default.removeItem(at: file(key, name))
                try FileManager.default.copyItem(at: from, to: file(key, name))
            }
            save(Song(key: key, title: "示範歌：點燃吧", engine: "iphone"))
            UserDefaults.standard.set(true, forKey: flag)
        } catch {
            delete(key)
        }
    }

    // MARK: audio files

    /// The file as added, kept as it was (source.<ext>).
    func sourceURL(_ key: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir(key), includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.lastPathComponent.hasPrefix("source.") && !$0.lastPathComponent.contains("-part") }
    }

    /// Keeps one copy of the added file (once), straight from where it was picked: the
    /// original may be in iCloud or deleted later, and plays until the song is separated.
    func keepSource(_ file: URL, _ key: String) throws {
        guard sourceURL(key) == nil else { return }
        try FileManager.default.createDirectory(at: dir(key), withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "m4a" : file.pathExtension.lowercased()
        try FileManager.default.copyItem(at: file, to: self.file(key, "source.\(ext)"))
    }

    var partNames: [String] { ["instrumental", "vocals"] }

    /// 伴奏 or 人聲: AAC, or a WAV left by an interrupted separation.
    func part(_ key: String, _ name: String) -> URL? {
        for ext in ["m4a", "wav"] {
            let u = file(key, "\(name).\(ext)")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    func isSeparated(_ key: String) -> Bool { part(key, "instrumental") != nil && part(key, "vocals") != nil }

    /// Bytes the song takes.
    func size(_ key: String) -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir(key), includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: caches

    func cachedBeats(_ key: String) -> BeatFile? {
        (try? Data(contentsOf: file(key, "beats.json"))).flatMap { try? JSONDecoder().decode(BeatFile.self, from: $0) }
    }

    /// Beats of decoded audio, saved for next time.
    func analyzeBeats(_ key: String, _ a: Stereo) -> BeatFile? {
        let cap = 8192
        var buf = [Double](repeating: 0, count: cap)
        var bpm = 0.0
        var downbeat: Int32 = 0
        let n = a.left.withUnsafeBufferPointer { l in
            a.right.withUnsafeBufferPointer { r in
                Int(sdj_analyze_beats_pcm(l.baseAddress, r.baseAddress, Int64(min(l.count, r.count)), 44_100, &buf, Int32(cap), &bpm, &downbeat))
            }
        }
        guard n >= 4, bpm > 0 else { return nil }
        let b = BeatFile(bpm: bpm, downbeat: Int(downbeat), beats: Array(buf.prefix(min(n, cap))))
        try? JSONEncoder().encode(b).write(to: file(key, "beats.json"))
        return b
    }

    // MARK: making the two parts

    /// 伴奏 and 人聲 in memory -> instrumental.m4a + vocals.m4a, encoded straight to AAC
    /// (no WAV in between). Blocking (seconds).
    func saveParts(_ key: String, inst: Stereo, voc: Stereo) throws {
        try FileManager.default.createDirectory(at: dir(key), withIntermediateDirectories: true)
        try Self.encodeAAC(inst, to: file(key, "instrumental.m4a"))
        try Self.encodeAAC(voc, to: file(key, "vocals.m4a"))
        for name in partNames { try? FileManager.default.removeItem(at: file(key, "\(name).wav")) }
        // Worked out again from these vocals on the next load.
        for c in ["vocal.act", "vocal.pitch"] { try? FileManager.default.removeItem(at: file(key, c)) }
    }

    /// An older Mac's stems (no karaoke files): every stem but `vocals` summed, then AAC.
    /// The stem files are deleted.
    func makeParts(_ key: String, stems: [URL], vocals: URL) throws {
        var inst: Stereo?
        for u in stems where u != vocals {
            let a = try Stereo.decode(u)
            if var i = inst {
                let n = min(i.left.count, a.left.count)
                i.left.removeLast(i.left.count - n); i.right.removeLast(i.right.count - n)
                for k in 0..<n { i.left[k] += a.left[k]; i.right[k] += a.right[k] }
                inst = i
            } else {
                inst = a
            }
        }
        guard let i = inst else { throw AppError("沒有伴奏的軌") }
        try saveParts(key, inst: i, voc: try Stereo.decode(vocals))
        for u in stems { try? FileManager.default.removeItem(at: u) }
    }

    /// 44.1 kHz stereo float -> AAC .m4a (256 kbps), through a -part file.
    static func encodeAAC(_ a: Stereo, to out: URL) throws {
        let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(out.deletingPathExtension().lastPathComponent)-part.m4a")
        try? FileManager.default.removeItem(at: tmp)
        do {
            guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false),
                  let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65_536) else { throw AppError("記憶體不足") }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000,
            ]
            let output = try AVAudioFile(forWriting: tmp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let n = a.count
            var at = 0
            while at < n {
                let len = min(65_536, n - at)
                guard let ch = buf.floatChannelData else { break }
                a.left.withUnsafeBufferPointer { ch[0].update(from: $0.baseAddress! + at, count: len) }
                a.right.withUnsafeBufferPointer { ch[1].update(from: $0.baseAddress! + at, count: len) }
                buf.frameLength = AVAudioFrameCount(len)
                try output.write(from: buf)
                at += len
            }
        }  // the file closes here
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
    }

    /// Takes the Mac's two karaoke files as they are.
    func keepParts(_ key: String, instrumental: URL, vocals: URL) throws {
        for (from, name) in [(instrumental, "instrumental"), (vocals, "vocals")] {
            for ext in ["m4a", "wav"] { try? FileManager.default.removeItem(at: file(key, "\(name).\(ext)")) }
            try FileManager.default.moveItem(at: from, to: file(key, "\(name).m4a"))
        }
        for c in ["vocal.act", "vocal.pitch"] { try? FileManager.default.removeItem(at: file(key, c)) }
    }

    /// A WAV -> AAC (.m4a, 256 kbps) next to it; the WAV is deleted. Blocking.
    @discardableResult
    static func compressWav(_ wav: URL, to dest: URL? = nil) throws -> URL {
        let out = dest ?? wav.deletingPathExtension().appendingPathExtension("m4a")
        let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(out.deletingPathExtension().lastPathComponent)-part.m4a")
        try? FileManager.default.removeItem(at: tmp)
        do {
            let input = try AVAudioFile(forReading: wav)
            let fmt = input.processingFormat
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: fmt.sampleRate,
                AVNumberOfChannelsKey: fmt.channelCount,
                AVEncoderBitRateKey: 256_000,
            ]
            let output = try AVAudioFile(forWriting: tmp, settings: settings, commonFormat: fmt.commonFormat, interleaved: fmt.isInterleaved)
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65_536) else { throw AppError("記憶體不足") }
            while input.framePosition < input.length {
                try input.read(into: buf)
                if buf.frameLength == 0 { break }
                try output.write(from: buf)
            }
        }  // both files close here
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
        try FileManager.default.removeItem(at: wav)
        return out
    }

    static func writeWav(left: [Float], right: [Float], sampleRate: Int, to url: URL) throws {
        let n = min(left.count, right.count)
        var data = Data(capacity: 44 + n * 4)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 4))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(2)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 4)); u16(4); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 4))
        var pcm = [Int16](repeating: 0, count: n * 2)
        for i in 0..<n {
            pcm[2 * i] = Int16(max(-1, min(1, left[i])) * 32767)
            pcm[2 * i + 1] = Int16(max(-1, min(1, right[i])) * 32767)
        }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    // MARK: ids

    /// SHA-256 of the first 1 MB + the size, 10 bytes hex (= the Mac's Library.fileID).
    static func fileKey(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 1 << 20)) ?? Data()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        var hasher = SHA256()
        hasher.update(data: head)
        hasher.update(data: withUnsafeBytes(of: size) { Data($0) })
        return hasher.finalize().prefix(10).map { String(format: "%02x", $0) }.joined()
    }
}

/// An error with a message for the screen.
struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

/// Decoded audio: 44.1 kHz stereo float.
struct Stereo {
    var left: [Float]
    var right: [Float]
    var count: Int { min(left.count, right.count) }

    /// Any format AVFoundation reads -> 44.1 kHz stereo float. Blocking.
    static func decode(_ url: URL) throws -> Stereo {
        let file = try AVAudioFile(forReading: url)
        let inFmt = file.processingFormat
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 2, interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else { throw AppError("不支援的格式") }
        if inFmt.channelCount == 1 { conv.channelMap = [0, 0] }
        var left = [Float](), right = [Float]()
        let estimate = Int(Double(file.length) * 44_100 / inFmt.sampleRate) + 4096
        left.reserveCapacity(estimate)
        right.reserveCapacity(estimate)
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: 65_536),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 65_536 * 2) else { throw AppError("記憶體不足") }
        var done = false
        while true {
            var err: NSError?
            let status = conv.convert(to: outBuf, error: &err) { _, st in
                if done { st.pointee = .endOfStream; return nil }
                do { try file.read(into: inBuf) } catch { done = true; st.pointee = .endOfStream; return nil }
                if inBuf.frameLength == 0 { done = true; st.pointee = .endOfStream; return nil }
                st.pointee = .haveData
                return inBuf
            }
            if let err { throw AppError(err.localizedDescription) }
            let n = Int(outBuf.frameLength)
            if n > 0, let ch = outBuf.floatChannelData {
                left.append(contentsOf: UnsafeBufferPointer(start: ch[0], count: n))
                right.append(contentsOf: UnsafeBufferPointer(start: ch[1], count: n))
            }
            if status == .endOfStream || status == .error || (n == 0 && done) { break }
        }
        guard !left.isEmpty else { throw AppError("讀不到聲音") }
        return Stereo(left: left, right: right)
    }

    /// Mono, every `factor` samples averaged (for the vocals' level and pitch).
    func mono(decimate factor: Int) -> [Float] {
        let f = max(1, factor)
        let n = count / f
        var out = [Float](repeating: 0, count: n)
        let g = 0.5 / Float(f)
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                for k in 0..<n {
                    var s: Float = 0
                    let o = k * f
                    for j in o..<(o + f) { s += l[j] + r[j] }
                    out[k] = s * g
                }
            }
        }
        return out
    }
}
