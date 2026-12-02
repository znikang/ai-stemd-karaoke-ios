import Foundation

/// One subtitle line on screen: lyric line `index`, each character with how far it is sung (0...1).
struct KtvLine: Equatable {
    var index: Int
    var pieces: [Piece]
    struct Piece: Equatable { var text: String; var done: Double }
}

/// What the two KTV rows show at one moment. Lines alternate between the rows: even
/// lines on the top row (from the left), odd lines on the bottom row (from the right).
/// While a line is sung the other row already shows the next one.
struct KtvFrame: Equatable {
    var top: KtvLine?
    var bottom: KtvLine?
    /// Countdown dots (0...4) in front of the line about to start.
    var dots = 0
    /// Which row the dots belong to (0 top, 1 bottom).
    var dotsRow = 0
    /// 「前奏」/「間奏」 with the seconds left.
    var label: String?
}

extension SongLyrics {
    /// Has times to sing along to (pasted plain lyrics have none until they are timed).
    var hasSync: Bool { lines.count > 1 && lines.contains { $0.t > 0 } }
}

/// The Android app's KtvLayout, the same rules.
enum KtvLayout {
    static let dotsGapMs = 4000
    static let breakMs = 8000

    /// When line `i` is done being sung: its last word when there is word timing; else the
    /// end of the singing heard in the vocals between this line and the next; else an estimate.
    static func lineEnd(_ l: SongLyrics, _ i: Int, _ vocal: [Bool]?) -> Int {
        let ws = l.words(of: i)
        if let last = ws.last, !(vocal?.isEmpty == false && estimated(ws)) { return last.t + last.d }
        let start = l.time(of: i)
        let chars = l.lines[i].text.count
        let next = i + 1 < l.lines.count ? l.time(of: i + 1) : start + chars * 400
        let estimate = start + max(300, min(next - start - 150, chars * 450 + 800))
        if let vocal, !vocal.isEmpty {
            let hop = VocalActivity.hopMs
            let from = max(0, min(vocal.count, start / hop))
            let to = max(from, min(vocal.count, min(next, start + 20_000) / hop))
            var lastOn = -1
            for k in from..<to where vocal[k] { lastOn = k }
            if lastOn >= 0 { return max((lastOn + 1) * hop + 200, start + 300) }
        }
        return estimate
    }

    /// Word timing filled in by the aligner (not heard): every word the same length, one
    /// right after the other. Such a line is better swept by the vocals.
    static func estimated(_ ws: [LyricWord]) -> Bool {
        guard ws.count >= 4 else { return false }
        let d0 = ws[0].d
        for k in 0..<(ws.count - 1) {
            if abs(ws[k].d - d0) > 2 { return false }
            if abs(ws[k + 1].t - ws[k].t - ws[k].d) > 2 { return false }
        }
        return true
    }

    /// A line without heard word timing, swept as it is sung: the colour moves on only
    /// while the vocals are heard and is through when the singing of the line ends.
    static func pacedPieces(_ l: SongLyrics, _ i: Int, _ now: Int, _ vocal: [Bool]) -> [KtvLine.Piece]? {
        let cs = l.lines[i].text.map(String.init)
        if cs.isEmpty { return [] }
        let hop = VocalActivity.hopMs
        let start = l.time(of: i)
        let end = lineEnd(l, i, vocal)
        let a = max(0, min(vocal.count, start / hop))
        let b = max(a, min(vocal.count, end / hop))
        var total = 0
        for k in a..<b where vocal[k] { total += 1 }
        if total < 3 { return nil }
        let p: Double
        if now <= start { p = 0 } else if now >= end { p = 1 } else {
            let nowK = now / hop
            var done = 0.0
            if a < min(b, nowK) { for k in a..<min(b, nowK) where vocal[k] { done += 1 } }
            if nowK >= a && nowK < b && vocal[nowK] { done += Double(now - nowK * hop) / Double(hop) }
            p = min(1, max(0, done / Double(total)))
        }
        let at = p * Double(cs.count)
        return cs.enumerated().map { j, c in KtvLine.Piece(text: c, done: min(1, max(0, at - Double(j)))) }
    }

    static func frame(_ l: SongLyrics, _ now: Int, _ vocal: [Bool]?) -> KtvFrame {
        let n = l.lines.count
        guard n > 0 else { return KtvFrame() }
        let cur = l.lineAt(now)
        if cur == n - 1 && now > lineEnd(l, cur, vocal) + 3000 { return KtvFrame() }  // sung: clear
        func sung(_ i: Int) -> [KtvLine.Piece] {
            if let v = vocal, !v.isEmpty, l.words(of: i).isEmpty || estimated(l.words(of: i)),
               let p = pacedPieces(l, i, now, v) { return p }
            return l.sungPieces(i, ms: now).map { KtvLine.Piece(text: $0.0, done: $0.1) }
        }
        func line(_ i: Int, _ singing: Bool) -> KtvLine? {
            guard i >= 0 && i < n else { return nil }
            let pieces = singing ? sung(i) : l.sungPieces(i, ms: Int.min / 4).map { KtvLine.Piece(text: $0.0, done: $0.1) }
            return KtvLine(index: i, pieces: pieces)
        }
        func rows(_ a: KtvLine?, _ b: KtvLine?) -> (KtvLine?, KtvLine?) {
            var top: KtvLine?, bottom: KtvLine?
            for x in [a, b].compactMap({ $0 }) { if x.index % 2 == 0 { top = x } else { bottom = x } }
            return (top, bottom)
        }
        // Waiting for line `up`: before the first line, or after a long enough pause.
        var up = -1
        if cur < 0 { up = 0 } else if cur + 1 < n {
            let end = lineEnd(l, cur, vocal)
            if now > end + 300 && l.time(of: cur + 1) - end > dotsGapMs { up = cur + 1 }
        }
        if up >= 0 {
            let left = l.time(of: up) - now
            let pause = up == 0 ? l.time(of: 0) : l.time(of: up) - lineEnd(l, up - 1, vocal)
            let (top, bottom) = rows(line(up, false), line(up + 1, false))
            let secs = Int((Double(left) / 1000).rounded(.up))
            let dots = left >= 1 && left <= dotsGapMs ? max(1, min(4, secs)) : (left > dotsGapMs ? 4 : 0)
            let label = pause > breakMs && left > dotsGapMs ? "\(up == 0 ? "前奏" : "間奏") \(secs) 秒" : nil
            return KtvFrame(top: top, bottom: bottom, dots: dots, dotsRow: up % 2, label: label)
        }
        let (top, bottom) = rows(line(cur, true), line(cur + 1, false))
        return KtvFrame(top: top, bottom: bottom)
    }
}
