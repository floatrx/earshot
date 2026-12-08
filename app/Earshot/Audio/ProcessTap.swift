import AVFoundation
import CoreAudio

/// A Core Audio process tap on a private aggregate device, delivering mono buffers to a writer.
final class ProcessTap: @unchecked Sendable {
    enum Target { case allExceptSelf, processes([AudioProcess]) }
    struct TapError: Error, LocalizedError {
        let what: String; let status: OSStatus
        var errorDescription: String? { "\(what) failed (\(status))" }
    }

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "net.floatrx.earshot.tap", qos: .userInteractive)
    private(set) var sampleRate: Double = 48000

    func prepare(_ target: Target) throws -> AVAudioFormat {
        let desc: CATapDescription
        switch target {
        case .allExceptSelf:
            desc = CATapDescription(monoGlobalTapButExcludeProcesses: AudioProcesses.own.map { [$0.objectID] } ?? [])
        case .processes(let list):
            desc = CATapDescription(monoMixdownOfProcesses: list.map(\.objectID))
        }
        desc.uuid = UUID()
        desc.name = "earshot"
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(desc, &tapID), "AudioHardwareCreateProcessTap")

        var asbd = CoreAudioProps.scalar(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())
            ?? AudioStreamBasicDescription()
        guard let format = AVAudioFormat(streamDescription: &asbd) else {
            throw TapError(what: "tap format", status: -1)
        }
        sampleRate = format.sampleRate

        let outDev = CoreAudioProps.scalar(AudioObjectID(kAudioObjectSystemObject),
                                           kAudioHardwarePropertyDefaultSystemOutputDevice, AudioObjectID(0)) ?? 0
        let outUID = CoreAudioProps.string(outDev, kAudioDevicePropertyDeviceUID) ?? ""
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "earshot-tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                               kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        try check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID), "AudioHardwareCreateAggregateDevice")
        return format
    }

    func start(format: AVAudioFormat, writer: TrackWriter) throws {
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, queue) { _, inData, inTime, _, _ in
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inData, deallocator: nil) else { return }
            writer.write(buf, hostTime: inTime.pointee.mHostTime)
        }, "AudioDeviceCreateIOProcIDWithBlock")
        try check(AudioDeviceStart(aggID, procID), "AudioDeviceStart")
    }

    func stop() {
        if let procID {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw TapError(what: what, status: status) }
    }
}
