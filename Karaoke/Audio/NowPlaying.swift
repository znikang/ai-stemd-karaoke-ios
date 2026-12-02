import MediaPlayer

/// Lock screen / Control Center / headphones: play / pause; the next-track button
/// (double-press on earbuds) switches 原唱／伴唱 like the Android app, previous = from the top.
@MainActor
final class NowPlaying {
    private weak var model: KaraokeModel?
    private var shown: (title: String, playing: Bool, second: Int)?

    init(_ model: KaraokeModel) {
        self.model = model
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.run { if !$0.playing { $0.togglePlay() } } ?? .commandFailed }
        c.pauseCommand.addTarget { [weak self] _ in self?.run { if $0.playing { $0.togglePlay() } } ?? .commandFailed }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.run { $0.togglePlay() } ?? .commandFailed }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.run { $0.setVocals(!$0.vocalsOn) } ?? .commandFailed }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.run { $0.seek(to: 0) } ?? .commandFailed }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            return self?.run { $0.seek(to: e.positionTime) } ?? .commandFailed
        }
        for cmd in [c.skipForwardCommand, c.skipBackwardCommand] { cmd.isEnabled = false }
    }

    private func run(_ f: (KaraokeModel) -> Void) -> MPRemoteCommandHandlerStatus {
        guard let model, model.current != nil else { return .noActionableNowPlayingItem }
        f(model)
        return .success
    }

    /// From the playback poll; only pushes changes.
    func update() {
        guard let m = model else { return }
        guard m.current != nil else {
            if shown != nil { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; shown = nil }
            return
        }
        let sec = Int(m.position)
        if let sh = shown, sh.title == m.title, sh.playing == m.playing, abs(sh.second - sec) < 5 { return }
        shown = (m.title, m.playing, sec)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: m.title,
            MPMediaItemPropertyArtist: m.vocalsOn ? "Fire卡啦Ok · 原唱" : "Fire卡啦Ok · 伴唱",
            MPMediaItemPropertyPlaybackDuration: m.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: m.position,
            MPNowPlayingInfoPropertyPlaybackRate: m.playing ? Double(m.tempo) : 0.0,
        ]
        MPNowPlayingInfoCenter.default().playbackState = m.playing ? .playing : .paused
    }
}
