// Throwaway spike: prove Core Audio process taps + voice-processed mic capture on this machine.
// Usage:
//   tapspike list
//   tapspike record <bundlePrefix|ALL> <seconds> <outDir>
import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

// MARK: - Core Audio property helpers

func addr(_ sel: AudioObjectPropertySelector,
          _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func readScalar<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
    var a = addr(sel)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
    return err == noErr ? value : nil
}

func readString(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
    var a = addr(sel)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var value: Unmanaged<CFString>?
    let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
    guard err == noErr, let v = value else { return nil }
    return v.takeRetainedValue() as String
}

func readIDs(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
    var a = addr(sel)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr else { return [] }
    return ids
}

struct AudioProcess {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let runningInput: Bool
    let runningOutput: Bool
}

func audioProcesses() -> [AudioProcess] {
    readIDs(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).map { id in
        AudioProcess(
            objectID: id,
            pid: readScalar(id, kAudioProcessPropertyPID, pid_t(-1)) ?? -1,
            bundleID: readString(id, kAudioProcessPropertyBundleID) ?? "",
            runningInput: (readScalar(id, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0) != 0,
            runningOutput: (readScalar(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0)
    }
}

func check(_ err: OSStatus, _ what: String) {
    if err != noErr {
        FileHandle.standardError.write("\(what) failed: \(err)\n".data(using: .utf8)!)
        exit(2)
    }
}

var timebase: mach_timebase_info_data_t = {
    var tb = mach_timebase_info_data_t()
    mach_timebase_info(&tb)
    return tb
}()

func hostSeconds(_ t: UInt64) -> Double { Double(t) * Double(timebase.numer) / Double(timebase.denom) / 1e9 }

// MARK: - Shared recording state (spike: unsynchronized is fine, one writer per file)

final class TrackWriter: @unchecked Sendable {
    let file: AVAudioFile
    var firstHostTime: UInt64 = 0
    var frames: Int64 = 0
    var peak: Float = 0
    init(url: URL, sampleRate: Double) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32,
                               interleaved: false)
    }
    // Writes channel 0 of `buf` as mono.
    func write(_ buf: AVAudioPCMBuffer, hostTime: UInt64) {
        if firstHostTime == 0 { firstHostTime = hostTime }
        let n = Int(buf.frameLength)
        guard n > 0, let src = buf.floatChannelData?[0],
              let mono = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n))
        else { return }
        mono.frameLength = AVAudioFrameCount(n)
        let stride = buf.format.isInterleaved ? Int(buf.format.channelCount) : 1
        let dst = mono.floatChannelData![0]
        for i in 0..<n {
            let v = src[i * stride]
            dst[i] = v
            peak = max(peak, abs(v))
        }
        do { try file.write(from: mono) } catch { print("write error: \(error)") }
        frames += Int64(n)
    }
}

// MARK: - Commands

func list() {
    print("objID   pid     in  out bundleID")
    for p in audioProcesses() {
        print(String(format: "%-7u %-7d %@   %@   %@", p.objectID, p.pid,
                     p.runningInput ? "Y" : "-", p.runningOutput ? "Y" : "-", p.bundleID))
    }
}

func defaultOutputUID() -> String {
    let dev = readScalar(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice,
                         AudioObjectID(0)) ?? 0
    return readString(dev, kAudioDevicePropertyDeviceUID) ?? ""
}

func record(prefix: String, seconds: Double, outDir: URL) throws {
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    let env = ProcessInfo.processInfo.environment
    // --- Mic side: AVAudioEngine with voice processing (AEC) ---
    let engine = AVAudioEngine()
    let input = engine.inputNode
    if env["SPIKE_SETDEV"] == "1" {
        var outDev = readScalar(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                AudioObjectID(0)) ?? 0
        var inDev = readScalar(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice,
                               AudioObjectID(0)) ?? 0
        let e1 = AudioUnitSetProperty(engine.outputNode.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                      kAudioUnitScope_Global, 0, &outDev, UInt32(MemoryLayout<AudioObjectID>.size))
        let e2 = AudioUnitSetProperty(input.audioUnit!, kAudioOutputUnitProperty_CurrentDevice,
                                      kAudioUnitScope_Global, 0, &inDev, UInt32(MemoryLayout<AudioObjectID>.size))
        print("set devices out=\(outDev) (\(e1)) in=\(inDev) (\(e2))")
    }
    if env["SPIKE_VP"] == "1" { do { try input.setVoiceProcessingEnabled(true) } catch { print("voice processing failed: \(error)") } }
    print("voice processing: \(input.isVoiceProcessingEnabled)")
    let micFormat = input.outputFormat(forBus: 0)
    print("mic format: \(micFormat.sampleRate) Hz, \(micFormat.channelCount) ch")
    let mic = try TrackWriter(url: outDir.appendingPathComponent("mic.caf"), sampleRate: micFormat.sampleRate)
    input.installTap(onBus: 0, bufferSize: 4096, format: micFormat) { buf, when in
        mic.write(buf, hostTime: when.hostTime)
    }
    // VPIO needs a running output graph: route the mic into the mixer at zero volume.
    let player = AVAudioPlayerNode()
    switch env["SPIKE_GRAPH"] ?? "input" {
    case "0": break
    case "player":
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: nil)
    case "nil":
        engine.connect(input, to: engine.mainMixerNode, format: nil)
        engine.mainMixerNode.outputVolume = 0
    default:
        engine.connect(input, to: engine.mainMixerNode, format: micFormat)
        engine.mainMixerNode.outputVolume = 0
    }
    print("outputNode VP: \(engine.outputNode.isVoiceProcessingEnabled), out in: \(engine.outputNode.inputFormat(forBus: 0)), out hw: \(engine.outputNode.outputFormat(forBus: 0))")
    engine.prepare()
    try engine.start()
    print("mic engine started")

    // --- System side: process tap -> private aggregate device -> IO proc ---
    let desc: CATapDescription
    if prefix == "ALL" {
        desc = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        print("tap: all system audio")
    } else {
        let matches = audioProcesses().filter {
            prefix.hasPrefix("pid:") ? "pid:\($0.pid)" == prefix
                : $0.bundleID.lowercased().hasPrefix(prefix.lowercased())
        }
        guard !matches.isEmpty else { print("no audio process matches \(prefix)"); exit(1) }
        for m in matches { print("tap includes pid \(m.pid) \(m.bundleID) out=\(m.runningOutput)") }
        desc = CATapDescription(monoMixdownOfProcesses: matches.map(\.objectID))
    }
    desc.uuid = UUID()
    desc.name = "earshot-spike-tap"
    desc.isPrivate = true
    desc.muteBehavior = .unmuted

    var tapID = AudioObjectID(kAudioObjectUnknown)
    check(AudioHardwareCreateProcessTap(desc, &tapID), "AudioHardwareCreateProcessTap")
    var tapASBD = readScalar(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())!
    print("tap format: \(tapASBD.mSampleRate) Hz, \(tapASBD.mChannelsPerFrame) ch, flags \(tapASBD.mFormatFlags)")
    let tapFormat = AVAudioFormat(streamDescription: &tapASBD)!

    let outUID = defaultOutputUID()
    let aggDesc: [String: Any] = [
        kAudioAggregateDeviceNameKey: "earshot-spike-agg",
        kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceMainSubDeviceKey: outUID,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceIsStackedKey: false,
        kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outUID]],
        kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true,
                                           kAudioSubTapUIDKey: desc.uuid.uuidString]],
    ]
    var aggID = AudioObjectID(kAudioObjectUnknown)
    check(AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID), "AudioHardwareCreateAggregateDevice")

    let sys = try TrackWriter(url: outDir.appendingPathComponent("system.caf"), sampleRate: tapFormat.sampleRate)
    var procID: AudioDeviceIOProcID?
    let ioQueue = DispatchQueue(label: "tap-io")
    check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, ioQueue) { _, inData, inTime, _, _ in
        guard let buf = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: inData, deallocator: nil)
        else { return }
        sys.write(buf, hostTime: inTime.pointee.mHostTime)
    }, "AudioDeviceCreateIOProcIDWithBlock")

    check(AudioDeviceStart(aggID, procID), "AudioDeviceStart")
    print("recording \(seconds) s …")
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))

    engine.stop()
    input.removeTap(onBus: 0)
    AudioDeviceStop(aggID, procID)
    AudioDeviceDestroyIOProcID(aggID, procID!)
    AudioHardwareDestroyAggregateDevice(aggID)
    AudioHardwareDestroyProcessTap(tapID)

    let s0 = hostSeconds(sys.firstHostTime), m0 = hostSeconds(mic.firstHostTime)
    let start = min(s0 > 0 ? s0 : .infinity, m0 > 0 ? m0 : .infinity)
    print("system: first host \(sys.firstHostTime), frames \(sys.frames), peak \(sys.peak), offset \(s0 - start)")
    print("mic:    first host \(mic.firstHostTime), frames \(mic.frames), peak \(mic.peak), offset \(m0 - start)")
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "" {
case "list": list()
case "record" where args.count == 5:
    do { try record(prefix: args[2], seconds: Double(args[3]) ?? 10, outDir: URL(fileURLWithPath: args[4])) }
    catch { print("error: \(error)"); exit(1) }
default:
    print("usage: tapspike list | tapspike record <bundlePrefix|ALL> <seconds> <outDir>")
    exit(64)
}
