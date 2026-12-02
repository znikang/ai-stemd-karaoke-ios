import Foundation

/// YIN pitch detection (de Cheveigné & Kawahara), for a singing voice.
enum Yin {
    static let minHz: Float = 70
    static let maxHz: Float = 1050

    /// Samples `detect` reads from `off`: the window plus the longest lag.
    static func span(_ w: Int, _ rate: Float) -> Int { w + Int(rate / minHz) + 2 }

    /// Pitch in Hz of x[off ..< off + span(w, rate)], or 0 when it is not periodic
    /// enough. `d` is scratch of at least span(w, rate) floats.
    static func detect(_ x: UnsafePointer<Float>, _ off: Int, _ w: Int, _ rate: Float, _ d: UnsafeMutablePointer<Float>,
                       threshold: Float = 0.15) -> Float {
        let tauMin = max(2, Int(rate / maxHz))
        let tauMax = Int(rate / minHz)
        var running: Float = 0
        d[0] = 1
        for tau in 1...(tauMax + 1) {
            var s: Float = 0
            var j = off
            let end = off + w
            while j < end {
                let q = x[j] - x[j + tau]
                s += q * q
                j += 1
            }
            running += s
            d[tau] = running > 0 ? s * Float(tau) / running : 1
        }
        var best = -1
        var tau = tauMin
        while tau <= tauMax {
            if d[tau] < threshold {
                while tau + 1 <= tauMax && d[tau + 1] < d[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        if best < 0 { return 0 }
        let a = d[best - 1], b = d[best], c = d[best + 1]
        let den = a + c - 2 * b
        let shift = abs(den) > 1e-9 ? max(-1, min(1, 0.5 * (a - c) / den)) : 0
        return rate / (Float(best) + shift)
    }

    static func midi(_ hz: Float) -> Float { 69 + 12 * log2(hz / 440) }
}

/// Where the separated vocals have singing, every 0.1 s: louder than −24 dB under the
/// vocals' loud parts (separation leaves a quieter bleed), never below −50 dBFS, gaps
/// under ½ s (breaths) filled in. Shows when a line is really done and where the 間奏 is.
enum VocalActivity {
    static let hopMs = 100

    /// Cached in vocal.act (a byte per 0.1 s); else worked out from `vocals`.
    static func load(_ cache: URL, vocals: Stereo?) -> [Bool]? {
        if let d = try? Data(contentsOf: cache), !d.isEmpty { return d.map { $0 != 0 } }
        guard let v = vocals else { return nil }
        let on = compute(v)
        try? Data(on.map { $0 ? 1 : 0 }).write(to: cache)
        return on
    }

    static func compute(_ v: Stereo) -> [Bool] {
        let hop = 44_100 * hopMs / 1000
        let n = v.count / hop
        var rms = [Float](repeating: 0, count: n)
        v.left.withUnsafeBufferPointer { l in
            v.right.withUnsafeBufferPointer { r in
                for k in 0..<n {
                    var acc: Float = 0
                    for i in (k * hop)..<((k + 1) * hop) {
                        let m = 0.5 * (l[i] + r[i])
                        acc += m * m
                    }
                    rms[k] = (acc / Float(hop)).squareRoot()
                }
            }
        }
        return activity(rms)
    }

    static func activity(_ rms: [Float]) -> [Bool] {
        let n = rms.count
        guard n > 0 else { return [] }
        let loud = rms.sorted()[min(n - 1, Int(Double(n) * 0.9))]
        if loud <= 1e-4 { return [Bool](repeating: false, count: n) }
        let floor = max(loud * 0.063, 0.003)
        var on = rms.map { $0 > floor }
        let fill = 500 / hopMs
        var last = -1_000_000
        for k in 0..<n where on[k] {
            if (2...fill).contains(k - last) { for g in (last + 1)..<k { on[g] = true } }
            last = k
        }
        return on
    }
}

/// The original singer's pitch every 20 ms, from the separated vocals: what 音準評分
/// compares the room's singing with. Kept as vocal.pitch (16-bit cents above MIDI 0
/// per frame, 0 = no pitch).
enum RefPitch {
    static let hopMs = 20

    static func load(_ cache: URL, vocals: Stereo?) -> [Int16]? {
        if let d = try? Data(contentsOf: cache), d.count >= 2 {
            return d.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        }
        guard let v = vocals else { return nil }
        let cents = track(v.mono(decimate: 4), rate: 44_100 / 4)
        _ = cents.withUnsafeBytes { try? Data($0).write(to: cache) }
        return cents
    }

    /// Pitch track of a voice: loud enough parts only, short blips dropped, octave slips mended.
    static func track(_ x: [Float], rate: Float) -> [Int16] {
        let hop = Int(rate * Float(hopMs) / 1000)
        let w = Int(rate * 0.032)
        let need = Yin.span(w, rate)
        let n = x.count > need ? (x.count - need) / hop + 1 : 0
        guard n > 0 else { return [] }
        var m = [Float](repeating: 0, count: n)
        x.withUnsafeBufferPointer { xp in
            let p = xp.baseAddress!
            var rms = [Float](repeating: 0, count: n)
            for k in 0..<n {
                var acc: Float = 0
                let o = k * hop
                for j in o..<(o + w) { acc += p[j] * p[j] }
                rms[k] = (acc / Float(w)).squareRoot()
            }
            let loud = rms.sorted()[min(n - 1, Int(Double(n) * 0.9))]
            let gate = max(loud * 0.1, 0.002)
            var d = [Float](repeating: 0, count: need + 2)
            d.withUnsafeMutableBufferPointer { dp in
                for k in 0..<n where rms[k] >= gate {
                    let hz = Yin.detect(p, k * hop, w, rate, dp.baseAddress!, threshold: 0.12)
                    if hz > 0 { m[k] = Yin.midi(hz) }
                }
            }
        }
        clean(&m)
        return m.map { $0 > 0 ? Int16(max(1, min(Float(Int16.max), ($0 * 100).rounded()))) : 0 }
    }

    /// Drops voiced runs under 60 ms, pulls octave slips back to their neighbours, median-of-3 smooths.
    static func clean(_ m: inout [Float]) {
        let n = m.count
        var k = 0
        while k < n {
            if m[k] <= 0 { k += 1; continue }
            var e = k
            while e < n && m[e] > 0 { e += 1 }
            if e - k < 3 { for i in k..<e { m[i] = 0 } }
            k = e
        }
        let src = m
        for i in 0..<n where src[i] > 0 {
            let around = (max(0, i - 4)...min(n - 1, i + 4)).map { src[$0] }.filter { $0 > 0 }.sorted()
            let med = around[around.count / 2]
            let diff = src[i] - med
            if abs(diff - 12) < 1.5 { m[i] = src[i] - 12 } else if abs(diff + 12) < 1.5 { m[i] = src[i] + 12 }
        }
        let o = m
        if n > 2 {
            for i in 1..<(n - 1) where o[i - 1] > 0 && o[i] > 0 && o[i + 1] > 0 {
                let a = o[i - 1], b = o[i], c = o[i + 1]
                m[i] = max(min(a, b), min(max(a, b), c))
            }
        }
    }

    /// The middle of the song's range (5th..95th percentile of its notes), MIDI.
    static func range(_ cents: [Int16]) -> (Float, Float)? {
        let v = cents.filter { $0 > 0 }.map { Float($0) / 100 }.sorted()
        guard v.count >= 10 else { return nil }
        return (v[Int(Double(v.count) * 0.05)], v[min(v.count - 1, Int(Double(v.count) * 0.95))])
    }
}

/// One point of the singer's pitch on the lane: song time (s), MIDI (in the tune's octave), 0..1 on pitch.
struct TrailPoint: Equatable { var t: Float; var midi: Float; var hit: Float }

/// The score of one phrase as it ends; `seq` counts phrases (a new one pops).
struct PhraseScore: Equatable { var score: Int; var seq: Int }

/// What the stage shows while scoring.
struct ScoreView: Equatable {
    var score: Int
    var trail: [TrailPoint]
    var active: Bool
    var phrase: PhraseScore?
}

/// The score at the end of a song.
struct ScoreResult: Equatable {
    var title: String
    var score: Int
    var best: Bool
}

/// 音準評分: the room's singing (from the mic, a pitch every ~20 ms) against the original
/// singer's pitch (`ref`, cents per 20 ms). The singer hears the song a little late and
/// sings a little late or early, so each sung pitch is compared with the best match in
/// about −0.4 … 0 s of song time. Octaves don't count against, 升降 Key moves the tune,
/// and room noise (the backing from the speaker) is learnt where nobody should sing.
final class PitchScorer: @unchecked Sendable {
    static let lag: Float = 0.15
    static let before = 12
    static let after = 6
    static let trailSeconds: Float = 2
    static let full: Float = 0.8

    let ref: [Int16]
    private let lock = NSLock()
    private var expected: Float = 0
    private var got: Float = 0
    private var noise: Float = 0.002
    private var trail: [TrailPoint] = []
    private let voicedTotal: Int
    /// The original's phrases (frame ranges): gaps under 0.5 s joined, at least 1 s sung.
    let phrases: [ClosedRange<Int>]
    private var pExp: [Float], pGot: [Float], pSung: [Int], pDone: [Bool]
    private var phrase: PhraseScore?
    private var seq = 0

    init(_ ref: [Int16]) {
        self.ref = ref
        voicedTotal = max(1, ref.filter { $0 > 0 }.count)
        var ps: [ClosedRange<Int>] = []
        var start = -1, end = -1, voiced = 0
        func close() { if start >= 0 && voiced >= 50 { ps.append(start...end) }; start = -1; voiced = 0 }
        for i in ref.indices where ref[i] > 0 {
            if start >= 0 && i - end > 25 { close() }
            if start < 0 { start = i }
            end = i
            voiced += 1
        }
        close()
        phrases = ps
        pExp = [Float](repeating: 0, count: ps.count)
        pGot = pExp
        pSung = [Int](repeating: 0, count: ps.count)
        pDone = [Bool](repeating: false, count: ps.count)
    }

    private func phraseOf(_ idx: Int) -> Int {
        var lo = 0, hi = phrases.count - 1
        while lo <= hi {
            let m = (lo + hi) / 2
            if idx < phrases[m].lowerBound { hi = m - 1 } else if idx > phrases[m].upperBound { lo = m + 1 } else { return m }
        }
        return -1
    }

    private func closePhrases(_ idx: Int) {
        for p in phrases.indices {
            let r = phrases[p]
            if r.upperBound + 5 > idx { break }
            if pDone[p] { continue }
            pDone[p] = true
            let voiced = r.filter { ref[$0] > 0 }.count
            if pSung[p] < 10 || pExp[p] < 0.5 * Float(voiced) { continue }
            seq += 1
            phrase = PhraseScore(score: max(0, min(100, Int((100 * pGot[p] / (Self.full * pExp[p])).rounded()))), seq: seq)
        }
    }

    private func refAt(_ i: Int, _ key: Int) -> Float {
        ref.indices.contains(i) && ref[i] > 0 ? Float(ref[i]) / 100 + Float(key) : 0
    }

    /// Semitone difference to the nearest octave, −6..6.
    static func fold(_ d: Float) -> Float {
        var x = d.truncatingRemainder(dividingBy: 12)
        if x > 6 { x -= 12 }
        if x < -6 { x += 12 }
        return x
    }

    /// One mic frame at song time `pos` (s): `midi` 0 when no pitch, `rms` its level.
    func feed(pos: Float, midi: Float, rms: Float, key: Int) {
        lock.lock(); defer { lock.unlock() }
        let center = pos - Self.lag
        let idx = Int(center * 1000 / Float(RefPitch.hopMs))
        guard idx >= 0 && idx < ref.count else { return }
        let lo = idx - Self.before, hi = idx + Self.after
        let expectSinging = refAt(idx, key) > 0
        if !((idx - 15)...(idx + 15)).contains(where: { refAt($0, key) > 0 }) {
            noise = max(0.0005, min(0.2, noise * 0.97 + rms * 0.03))
        }
        let sung = midi > 0 && rms > noise * 2 && rms > 0.002
        let ph = phraseOf(idx)
        closePhrases(idx)
        if expectSinging {
            expected += 1
            if ph >= 0 { pExp[ph] += 1 }
        }
        guard sung else { return }
        if ph >= 0 { pSung[ph] += 1 }
        var best: Float = 99, bestRef: Float = 0
        for i in lo...hi {
            let r = refAt(i, key)
            if r <= 0 { continue }
            let d = abs(Self.fold(midi - r))
            if d < best { best = d; bestRef = r }
        }
        let hit: Float = best <= 0.75 ? 1 : (best <= 2 ? 1 - (best - 0.75) / 1.25 : 0)
        if expectSinging {
            got += hit
            if ph >= 0 { pGot[ph] += hit }
        }
        let near = bestRef > 0 ? bestRef : ((lo...hi).map { refAt($0, key) }.first { $0 > 0 } ?? 0)
        let shown = near > 0 ? midi + 12 * ((near - midi) / 12).rounded() : midi
        trail.append(TrailPoint(t: center, midi: shown, hit: hit))
        trail.removeAll { $0.t < center - Self.trailSeconds || $0.t > center + 0.5 }
    }

    func score() -> Int {
        lock.lock(); defer { lock.unlock() }
        return scoreLocked()
    }

    private func scoreLocked() -> Int {
        expected < 25 ? 0 : max(0, min(100, Int((100 * got / (Self.full * expected)).rounded())))
    }

    /// Enough of the song was sung along to give a final score.
    func complete() -> Bool {
        lock.lock(); defer { lock.unlock() }
        return expected >= Float(voicedTotal) * 0.5
    }

    func view(active: Bool) -> ScoreView {
        lock.lock(); defer { lock.unlock() }
        return ScoreView(score: scoreLocked(), trail: trail, active: active, phrase: phrase)
    }
}
