import AVFoundation

/// The raw microphone (no voice processing: it fails to initialise on macOS 26, see spike-tap.md).
final class MicRecorder: @unchecked Sendable {
    private let engine = AVAudioEngine()

    var sampleRate: Double { engine.inputNode.outputFormat(forBus: 0).sampleRate }

    func start(writer: TrackWriter) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buf, when in
            writer.write(buf, hostTime: when.hostTime)
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }
}
