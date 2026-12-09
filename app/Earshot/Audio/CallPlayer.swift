import AVFoundation
import Observation

/// Plays a call from any second: the mic and the call-app tracks together, each shifted by its start offset.
/// Only encoded calls (`<track>.m4a`) can play; a call still in CAF or without audio has `available == false`.
@MainActor @Observable
final class CallPlayer {
    private(set) var dir: URL?
    private(set) var available = false
    /// The bar is shown from the first play until ✕.
    private(set) var isActive = false
    private(set) var isPlaying = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0

    private var players: [(player: AVAudioPlayer, offset: Double)] = []
    private var startDevice: TimeInterval = 0
    private var startPosition: Double = 0
    private var ticker: Timer?

    /// The playable tracks of a call: `<track>.m4a` with the track's offset from the start.
    nonisolated static func tracks(in dir: URL, meeting: MeetingFile?) -> [(url: URL, offset: Double)] {
        let names = meeting.map { Array($0.tracks.keys) } ?? ["mic", "system"]
        return names.sorted().compactMap { name in
            let url = dir.appendingPathComponent("\(name).m4a")
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return (url, meeting?.trackStartOffsets[name] ?? 0)
        }
    }

    /// Points the player at a call; stops whatever played before.
    func load(_ dir: URL, meeting: MeetingFile?) {
        guard dir != self.dir else { return }
        close()
        self.dir = dir
        players = Self.tracks(in: dir, meeting: meeting).compactMap { t in
            guard let p = try? AVAudioPlayer(contentsOf: t.url) else { return nil }
            p.prepareToPlay()
            return (p, t.offset)
        }
        duration = players.map { $0.player.duration + $0.offset }.max() ?? 0
        available = !players.isEmpty && duration > 0
    }

    func play(from t: Double) {
        guard available else { return }
        pauseAll()
        let start = min(max(0, t), max(0, duration - 0.5))
        // One device clock for both tracks, a few ms ahead, so they start in step.
        let base = (players.first?.player.deviceCurrentTime ?? 0) + 0.05
        for (p, offset) in players {
            let local = start - offset
            if local >= p.duration { continue }
            p.currentTime = max(0, local)
            p.play(atTime: base + max(0, -local))
        }
        startDevice = base
        startPosition = start
        position = start
        isActive = true
        isPlaying = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func toggle() {
        if isPlaying { pause() } else { play(from: position >= duration - 0.5 ? 0 : position) }
    }

    func pause() {
        guard isPlaying else { return }
        tick()
        pauseAll()
        isPlaying = false
        ticker?.invalidate()
        ticker = nil
    }

    /// Scrubbing: jumps, and keeps playing only if it was playing.
    func seek(_ t: Double) {
        if isPlaying { play(from: t) } else { position = min(max(0, t), duration) }
    }

    /// ✕, or another call: stops and hides the bar.
    func close() {
        pause()
        players = []
        dir = nil
        available = false
        isActive = false
        position = 0
        duration = 0
    }

    private func pauseAll() { players.forEach { $0.player.pause() } }

    private func tick() {
        guard isPlaying, let clock = players.first?.player.deviceCurrentTime else { return }
        position = min(duration, startPosition + max(0, clock - startDevice))
        if position >= duration - 0.05 {
            pauseAll()
            isPlaying = false
            ticker?.invalidate()
            ticker = nil
        }
    }
}
