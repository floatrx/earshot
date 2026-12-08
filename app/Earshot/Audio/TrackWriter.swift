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

    init(url: URL, sampleRate: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    var firstHostTime: UInt64 { lock.withLock { _firstHostTime } }
    var frames: Int64 { lock.withLock { _frames } }

    /// Peak of the latest buffer, decaying, 0…1.
    var level: Float { lock.withLock { _level } }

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
        lock.withLock {
            guard !closed else { return }
            if _firstHostTime == 0 { _firstHostTime = hostTime }
            try? file.write(from: mono)
            _frames += Int64(n)
            _level = max(peakNow, _level * 0.8)
        }
    }

    func close() {
        lock.withLock { closed = true }
    }
}
