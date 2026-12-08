import Foundation

struct MeetingRef: Identifiable, Hashable {
    var url: URL
    var meeting: MeetingFile?
    var status: StatusFile?
    var id: URL { url }
    var title: String { url.lastPathComponent }
    var startedAt: Date { meeting.flatMap { ISODate.date($0.startedAt) } ?? .distantPast }

    /// A recording that never got `endedAt` while its CAF files are still there: the app died mid-call.
    var isInterrupted: Bool {
        guard let m = meeting, m.mode != .import, m.endedAt == nil else { return false }
        return m.tracks.values.contains { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
    }
}

/// Meeting folders: `<root>/<Project>/<yyyy-MM-dd HHmm App>/`.
@MainActor
final class MeetingStore {
    var root: URL

    init(root: URL) { self.root = root }

    func meetings(in project: String) -> [MeetingRef] {
        let dir = root.appendingPathComponent(project)
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil,
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap(load).sorted { $0.startedAt > $1.startedAt }
    }

    func load(_ url: URL) -> MeetingRef? {
        let file = url.appendingPathComponent("meeting.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return MeetingRef(url: url, meeting: try? ContractIO.load(MeetingFile.self, from: file),
                          status: try? ContractIO.load(StatusFile.self, from: url.appendingPathComponent("status.json")))
    }

    /// Creates the folder and its `meeting.json`. A name collision adds ` (2)`, ` (3)`, …
    func createMeeting(project: String, appName: String, bundleId: String, mode: MeetingMode,
                       ownerName: String, at date: Date = Date()) throws -> URL {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd HHmm"
        let base = "\(fmt.string(from: date)) \(appName.replacingOccurrences(of: "/", with: "-"))"
        let parent = root.appendingPathComponent(project)
        var url = parent.appendingPathComponent(base)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = parent.appendingPathComponent("\(base) (\(n))")
            n += 1
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let tracks = mode == .import ? ["system": "system.caf"] : ["mic": "mic.caf", "system": "system.caf"]
        let meeting = MeetingFile(project: project, appName: appName, bundleId: bundleId, mode: mode,
                                  startedAt: ISODate.string(date), endedAt: nil, tracks: tracks,
                                  trackStartOffsets: tracks.mapValues { _ in 0 }, ownerName: ownerName)
        try ContractIO.save(meeting, to: url.appendingPathComponent("meeting.json"))
        return url
    }

    func update(_ url: URL, _ change: (inout MeetingFile) -> Void) throws {
        let file = url.appendingPathComponent("meeting.json")
        var m = try ContractIO.load(MeetingFile.self, from: file)
        change(&m)
        try ContractIO.save(m, to: file)
    }
}

enum MeetingChip: Equatable {
    case recording, interruptedOrRecording, interrupted, queued, processing(String), failed(String)
    case unknownSpeakers(Int), done

    var title: String {
        switch self {
        case .recording: "Запис"
        case .interruptedOrRecording, .interrupted: "Запис перервано"
        case .queued: "У черзі"
        case .processing(let step): "Обробка: \(step)"
        case .failed: "Помилка"
        case .unknownSpeakers(let n): "⚠️ \(n) невідомих"
        case .done: "Готово"
        }
    }
}

extension MeetingRef {
    /// The status chip for the meeting list; `recordingDir` is the folder being recorded right now.
    func chip(recordingDir: URL?) -> MeetingChip {
        if recordingDir == url { return .recording }
        guard let m = meeting else { return .failed("meeting.json") }
        if m.endedAt == nil { return isInterrupted ? .interrupted : .interruptedOrRecording }
        guard let st = status else { return .queued }
        if let f = st.failed { return .failed(f.step) }
        if let step = st.firstPending {
            return st.steps[step]?.state == .running ? .processing(step) : .queued
        }
        return st.unknownSpeakers > 0 ? .unknownSpeakers(st.unknownSpeakers) : .done
    }
}

/// The user's answer for one speaker in the naming UI.
struct SpeakerChoice: Hashable {
    var id: String
    var name: String
    var role: String?
}

enum Roles {
    static let all = ["Розробник", "TL", "PM", "Дизайнер", "QA", "Аналітик", "Клієнт", "Інше"]
}

extension MeetingStore {
    /// Marks the chosen speakers confirmed, teaches the project roster, and re-runs the text steps.
    func confirmSpeakers(in dir: URL, _ choices: [SpeakerChoice], projects: ProjectStore,
                         enqueue: (URL, String?) -> Void) throws {
        let url = dir.appendingPathComponent("speakers.json")
        var file = try ContractIO.load(SpeakersFile.self, from: url)
        let project = try ContractIO.load(MeetingFile.self, from: dir.appendingPathComponent("meeting.json")).project
        for choice in choices {
            let name = choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, let i = file.speakers.firstIndex(where: { $0.id == choice.id }) else { continue }
            file.speakers[i].name = name
            file.speakers[i].role = choice.role
            file.speakers[i].confidence = 1
            file.speakers[i].confirmed = true
            if project != ProjectStore.inbox {
                try projects.addPerson(Person(name: name, role: choice.role), to: project)
            }
        }
        try ContractIO.save(file, to: url)
        enqueue(dir, "clean")
    }
}
