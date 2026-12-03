import AVFoundation
import Foundation
import os

/// Separation on the iPhone itself: htdemucs (4 stems: drums, bass, other,
/// vocals; the karaoke app keeps vocals + the other three summed) through the
/// same C++ code as the Android apps, with ONNX Runtime's
/// Core ML provider on the Neural Engine / GPU. The model (split ONNX, from the
/// Android repo's "models" release) is downloaded on first use.
final class LocalSeparator: @unchecked Sendable {
    static let release = "https://github.com/znikang/ai-stemdj/releases/download/models/"
    static let manifestName = "htdemucs_parts.txt"

    let modelDir: URL
    private let cacheDir: URL
    private var sep: OpaquePointer?
    private let lock = NSLock()
    private(set) var report = ""

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        modelDir = support.appendingPathComponent("models/htdemucs", isDirectory: true)
        cacheDir = support.appendingPathComponent("models/cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    var manifestURL: URL { modelDir.appendingPathComponent(Self.manifestName) }

    /// Part files the manifest lists ("part <file>" lines).
    private func parts() -> [String] {
        guard let text = try? String(contentsOf: manifestURL, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let w = line.split(separator: " ")
            return w.count >= 2 && w[0] == "part" ? String(w[1]) : nil
        }
    }

    var modelReady: Bool {
        let p = parts()
        return !p.isEmpty && p.allSatisfy { FileManager.default.fileExists(atPath: modelDir.appendingPathComponent($0).path) }
    }

    /// Downloads the manifest and the parts that are missing.
    func downloadModel(progress: @escaping (Double) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: manifestURL.path) {
            try await fetch(Self.manifestName)
        }
        let p = parts()
        guard !p.isEmpty else { throw SepError.message("模型清單是空的") }
        for (i, name) in p.enumerated() where !FileManager.default.fileExists(atPath: modelDir.appendingPathComponent(name).path) {
            progress(Double(i) / Double(p.count))
            try await fetch(name)
        }
        progress(1)
    }

    private func fetch(_ name: String) async throws {
        let (tmp, resp) = try await URLSession.shared.download(from: URL(string: Self.release + name)!)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw SepError.message("下載 \(name) 失敗") }
        let dest = modelDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    enum SepError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// Blocking: decode `file`, separate, write the 4 WAVs into `outDir`.
    /// Call from a background thread. `onProgress` gets 0…1 (decode = first 3 %).
    /// Separates `file` into 伴奏 (every stem but the vocals, summed) and 人聲, in memory:
    /// no stem files are written (they go straight to AAC, SongStore.saveParts).
    func separateParts(file: URL, useCoreML: Bool, onProgress: @escaping (String, Double) -> Void) throws -> (inst: Stereo, voc: Stereo) {
        lock.lock()
        defer { lock.unlock() }
        if sep == nil {
            onProgress("第一次：準備模型（Core ML 編譯，約 1 分鐘）", 0)
            var err: UnsafePointer<CChar>?
            sep = sdj_separator_load(manifestURL.path, cacheDir.path, useCoreML, &err)
            guard let s = sep else { throw SepError.message(err.map { String(cString: $0) } ?? "模型載入失敗") }
            report = String(cString: sdj_separator_report(s))
                + String(format: "可用記憶體：%.1f GB", Double(os_proc_available_memory()) / 1e9)
        }
        guard let s = sep else { throw SepError.message("模型載入失敗") }
        onProgress("解碼音檔", 0)
        let audio = try Stereo.decode(file)
        let n = audio.count

        // Poll the C++ progress while it runs.
        final class Flag: @unchecked Sendable {
            private let lock = NSLock()
            private var v = true
            var value: Bool { get { lock.lock(); defer { lock.unlock() }; return v } set { lock.lock(); v = newValue; lock.unlock() } }
        }
        let running = Flag()
        let poller = Thread {
            while running.value {
                onProgress("分離人聲中", 0.03 + 0.97 * Double(sdj_separator_progress(s)))
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        poller.start()
        defer { running.value = false }
        var il = [Float](repeating: 0, count: n), ir = il, vl = il, vr = il
        let err: UnsafePointer<CChar>? = audio.left.withUnsafeBufferPointer { l in
            audio.right.withUnsafeBufferPointer { r in
                il.withUnsafeMutableBufferPointer { a in
                    ir.withUnsafeMutableBufferPointer { b in
                        vl.withUnsafeMutableBufferPointer { c in
                            vr.withUnsafeMutableBufferPointer { d in
                                sdj_separate_parts(s, l.baseAddress, r.baseAddress, Int64(n),
                                                   a.baseAddress, b.baseAddress, c.baseAddress, d.baseAddress)
                            }
                        }
                    }
                }
            }
        }
        if let err { throw SepError.message(String(cString: err)) }
        onProgress("完成", 1)
        return (Stereo(left: il, right: ir), Stereo(left: vl, right: vr))
    }

    /// Frees the model (~1–2 GB) when no song is waiting, e.g. before SenseVoice runs.
    func unload() {
        lock.lock()
        defer { lock.unlock() }
        if let s = sep { sdj_separator_free(s) }
        sep = nil
    }

    func cancel() {
        if let s = sep { sdj_separator_cancel(s) }
    }
}
