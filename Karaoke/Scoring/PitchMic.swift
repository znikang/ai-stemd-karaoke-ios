import AVFoundation

/// The iPhone's own microphone, listened to for 音準評分 only: the pitch of what the room
/// sings, 50 times a second. Nothing is recorded or kept, and nothing is played back.
/// Its own AVAudioEngine (the song plays through AudioEngine's); the audio session is
/// switched to play-and-record while it runs (AudioEngine.setRecording).
final class PitchMic: @unchecked Sendable {
    static let rate: Float = 16_000
    static let hop = 320  // 20 ms at 16 kHz

    private let engine = AVAudioEngine()
    private var running = false
    private let onFrame: (_ hostTime: UInt64, _ midi: Float, _ rms: Float) -> Void

    // The analysis window (16 kHz), newest at the end, and scratch for YIN.
    private let w = Int(PitchMic.rate * 0.032)
    private lazy var span = Yin.span(w, PitchMic.rate)
    private lazy var buf = [Float](repeating: 0, count: span)
    private lazy var d = [Float](repeating: 0, count: span + 2)
    private var pending: [Float] = []
    private var decimate = 3
    private var acc: Float = 0
    private var accN = 0

    var isRunning: Bool { running }

    init(onFrame: @escaping (_ hostTime: UInt64, _ midi: Float, _ rms: Float) -> Void) {
        self.onFrame = onFrame
    }

    static var permission: AVAudioApplication.recordPermission { AVAudioApplication.shared.recordPermission }

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Starts listening (permission must be granted). false if the mic can't be opened.
    func start() -> Bool {
        if running { return true }
        guard Self.permission == .granted else { return false }
        let input = engine.inputNode
        let fmt = input.inputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { return false }
        decimate = max(1, Int((fmt.sampleRate / Double(Self.rate)).rounded()))
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] b, when in
            self?.process(b, when)
        }
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            return false
        }
        running = true
        return true
    }

    func stop() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        running = false
        pending.removeAll()
    }

    /// Audio thread of the tap: down to ~16 kHz mono, then a pitch every 320 samples.
    private func process(_ b: AVAudioPCMBuffer, _ when: AVAudioTime) {
        guard let ch = b.floatChannelData else { return }
        let n = Int(b.frameLength)
        let x = ch[0]
        for i in 0..<n {
            acc += x[i]
            accN += 1
            if accN == decimate {
                pending.append(acc / Float(decimate))
                acc = 0
                accN = 0
            }
        }
        let hop = Self.hop
        while pending.count >= hop {
            buf.removeFirst(hop)
            buf.append(contentsOf: pending.prefix(hop))
            pending.removeFirst(hop)
            var e: Float = 0
            for i in 0..<w { e += buf[i] * buf[i] }
            let rms = (e / Float(w)).squareRoot()
            var hz: Float = 0
            if rms > 0.001 {
                hz = buf.withUnsafeBufferPointer { bp in
                    d.withUnsafeMutableBufferPointer { dp in
                        Yin.detect(bp.baseAddress!, 0, w, Self.rate, dp.baseAddress!, threshold: 0.15)
                    }
                }
            }
            // The analysed window's middle is this long before the newest sample.
            let ageSamples = Double(span - w / 2 + pending.count)
            let age = ageSamples / Double(Self.rate)
            let host = when.hostTime &+ AVAudioTime.hostTime(forSeconds: Double(n) / b.format.sampleRate)
            let at = host > AVAudioTime.hostTime(forSeconds: age) ? host - AVAudioTime.hostTime(forSeconds: age) : host
            onFrame(at, hz > 0 ? Yin.midi(hz) : 0, rms)
        }
    }
}
