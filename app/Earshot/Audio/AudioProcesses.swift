import CoreAudio
import Foundation

// Core Audio process objects (macOS 14.2+): who plays and who reads the mic.

struct AudioProcess: Hashable, Sendable {
    let objectID: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let isRunningInput: Bool
    let isRunningOutput: Bool
}

enum CoreAudioProps {
    static func address(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func scalar<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ initial: T) -> T? {
        var a = address(sel)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
        return err == noErr ? value : nil
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let err = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(obj, &a, 0, nil, &size, $0) }
        guard err == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> [AudioObjectID] {
        var a = address(sel)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
}

enum AudioProcesses {
    static func all() -> [AudioProcess] {
        CoreAudioProps.ids(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList).map { id in
            AudioProcess(
                objectID: id,
                pid: CoreAudioProps.scalar(id, kAudioProcessPropertyPID, pid_t(-1)) ?? -1,
                bundleID: CoreAudioProps.string(id, kAudioProcessPropertyBundleID) ?? "",
                isRunningInput: (CoreAudioProps.scalar(id, kAudioProcessPropertyIsRunningInput, UInt32(0)) ?? 0) != 0,
                isRunningOutput: (CoreAudioProps.scalar(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0)
        }
    }

    /// Case-insensitive prefix match: Arc's helpers report `company.thebrowser.browser.helper`.
    static func matching(prefix: String, in list: [AudioProcess] = all()) -> [AudioProcess] {
        let p = prefix.lowercased()
        return list.filter { !$0.bundleID.isEmpty && $0.bundleID.lowercased().hasPrefix(p) }
    }

    static var own: AudioProcess? { all().first { $0.pid == getpid() } }
}

enum HostTime {
    private static let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    static func seconds(_ t: UInt64) -> Double {
        Double(t) * Double(timebase.numer) / Double(timebase.denom) / 1e9
    }
}
