import AVFoundation
import Foundation

/// Writes channel 0 of incoming buffers to a mono 16-bit CAF. Called from audio threads; the
/// level and the first host time are read from the main thread under a lock.
final class TrackWriter: @unchecked Sendable {
    private let file: AVAudioFile
    private let lock = NSLock()
    private var _firstHostTime: UInt64 = 0
    private var _level: Float = 0
    private var _frames: Int64 = 0
    private var closed = false
    private let sampleRate: Double
    private var _gapSeconds: Double = 0

    /// Frames of silence to insert before a buffer stamped `hostSeconds` after the first one, so a stall in
    /// the IO callbacks keeps its real length instead of pulling everything after it earlier. Jitter under
    /// `tolerance` seconds is ignored.
    static func gapFrames(written: Int64, hostSecondsSinceFirst: Double, sampleRate: Double,
                          tolerance: Double = 0.25) -> Int64 {
        let expected = Int64((hostSecondsSinceFirst * sampleRate).rounded())
        let gap = expected - written
        return Double(gap) > tolerance * sampleRate ? gap : 0
    }

    init(url: URL, sampleRate: Double) throws {
        self.sampleRate = sampleRate
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    var firstHostTime: UInt64 { lock.withLock { _firstHostTime } }
    var frames: Int64 { lock.withLock { _frames } }
    /// Total silence inserted for stalls, in seconds.
    var gapSeconds: Double { lock.withLock { _gapSeconds } }

    /// Peak of the latest buffer, decaying, 0…1. Its own lock: the UI never waits behind a long file write.
    var level: Float { levelLock.withLock { _level } }
    private let levelLock = NSLock()

    func write(_ buf: AVAudioPCMBuffer, hostTime: UInt64) {
        let n = Int(buf.frameLength)
        guard n > 0, let src = buf.floatChannelData?[0],
              let mono = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n))
        else { return }
        mono.frameLength = AVAudioFrameCount(n)
        let stride = buf.format.isInterleaved ? Int(buf.format.channelCount) : 1
        let dst = mono.floatChannelData![0]
        var peak: Float = 0
        for i in 0..<n {
            let v = src[i * stride]
            dst[i] = v
            peak = max(peak, abs(v))
        }
        let peakNow = peak
        levelLock.withLock { _level = max(peakNow, _level * 0.8) }
        lock.withLock {
            guard !closed else { return }
            if _firstHostTime == 0 { _firstHostTime = hostTime }
            let since = HostTime.seconds(hostTime) - HostTime.seconds(_firstHostTime)
            var gap = Self.gapFrames(written: _frames, hostSecondsSinceFirst: since, sampleRate: sampleRate)
            if gap > 0 { _gapSeconds += Double(gap) / sampleRate }
            while gap > 0, let silence = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                          frameCapacity: AVAudioFrameCount(min(gap, 48000))) {
                silence.frameLength = silence.frameCapacity
                silence.floatChannelData![0].update(repeating: 0, count: Int(silence.frameLength))
                try? file.write(from: silence)
                _frames += Int64(silence.frameLength)
                gap -= Int64(silence.frameLength)
            }
            try? file.write(from: mono)
            _frames += Int64(n)

        }
    }

    func close() {
        lock.withLock { closed = true }
    }
}
