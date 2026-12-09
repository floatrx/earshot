import Foundation

struct MeetingRef: Identifiable, Hashable {
    var url: URL
    var meeting: MeetingFile?
    var status: StatusFile?
    /// Named participants (ME first) for the list row.
    var faces: [Face] = []
    /// The owner's status and comments (`notes.json`); nil = TODO with no notes.
    var notes: NotesFile?
    /// Tasks from the summary's «Задачі» section.
    var tasks: [SummaryTask] = []
    var id: URL { url }
    /// Checked-off and total summary tasks; nil when the summary has none.
    var taskProgress: (done: Int, total: Int)? {
        guard !tasks.isEmpty else { return nil }
        return (tasks.filter { notes?.isDone($0) ?? false }.count, tasks.count)
    }
    var allTasksDone: Bool { taskProgress.map { $0.done == $0.total } ?? false }
    var callStatus: CallStatus { notes?.status ?? .todo }
    var commentCount: Int { notes?.comments.count ?? 0 }
    /// Recorded length, nil while recording.
    var duration: TimeInterval? {
        guard let m = meeting, let a = ISODate.date(m.startedAt), let b = m.endedAt.flatMap(ISODate.date) else { return nil }
        return max(0, b.timeIntervalSince(a))
    }
    var title: String { url.lastPathComponent }
    /// What the call was about: the user's title, else the topic the pipeline recognised.
    var subtitle: String? { [meeting?.title, meeting?.topic].compactMap { $0?.nonEmpty }.first }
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
        let roster = roster(of: project)
        let people = PeopleStore.load(root: root)
        return urls.compactMap { load($0, roster: roster, people: people) }.sorted { $0.startedAt > $1.startedAt }
    }

    func roster(of project: String) -> [Person] {
        let file = root.appendingPathComponent(project).appendingPathComponent("project.json")
        return (try? ContractIO.load(ProjectFile.self, from: file))?.people ?? []
    }

    func load(_ url: URL, roster: [Person] = [], people: [Teammate] = []) -> MeetingRef? {
        let file = url.appendingPathComponent("meeting.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let speakers = try? ContractIO.load(SpeakersFile.self, from: url.appendingPathComponent("speakers.json"))
        return MeetingRef(url: url, meeting: try? ContractIO.load(MeetingFile.self, from: file),
                          status: try? ContractIO.load(StatusFile.self, from: url.appendingPathComponent("status.json")),
                          faces: Self.faces(speakers, roster: roster, people: people),
                          notes: NotesStore.load(url), tasks: SummaryTasks.load(url))
    }

    /// Named, recognised speakers with their faces, ME first; unknown speakers are left out of the row.
    static func faces(_ file: SpeakersFile?, roster: [Person], people: [Teammate] = []) -> [Face] {
        let named = (file?.speakers ?? []).filter { !$0.isUnknown && ($0.name?.nonEmpty != nil) }
            .sorted { ($0.id == "ME" ? 0 : 1, -$0.talkSeconds) < ($1.id == "ME" ? 0 : 1, -$1.talkSeconds) }
        return named.map { s in
            Face(name: s.name!, index: Avatars.face(for: s.name!, people: people, roster: roster), isOwner: s.id == "ME")
        }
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

    struct MoveError: Error, LocalizedError {
        let errorDescription: String?
    }

    /// Moves a call folder into another project and rewrites `meeting.json.project`. A name clash gets
    /// a « (2)» suffix. The caller must not move a call that is being recorded or processed.
    @discardableResult
    func move(_ url: URL, toProject project: String) throws -> URL {
        let fm = FileManager.default
        let target = root.appendingPathComponent(project)
        guard url.deletingLastPathComponent().standardizedFileURL != target.standardizedFileURL else { return url }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        var dest = target.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = target.appendingPathComponent("\(url.lastPathComponent) (\(n))")
            n += 1
        }
        // meeting.json first, rolled back if the move fails: folder and project name never disagree.
        let previous = try ContractIO.load(MeetingFile.self, from: url.appendingPathComponent("meeting.json")).project
        try update(url) { $0.project = project }
        do {
            try fm.moveItem(at: url, to: dest)
        } catch {
            try? update(url) { $0.project = previous }
            throw error
        }
        return dest
    }

    /// `<root>/.archive`: hidden, so projects, scans and the pipeline never see archived calls.
    var archiveRoot: URL { root.appendingPathComponent(".archive") }

    /// Every archived call, newest first.
    func archived() -> [MeetingRef] {
        let fm = FileManager.default
        let projects = (try? fm.contentsOfDirectory(at: archiveRoot, includingPropertiesForKeys: nil,
                                                    options: .skipsHiddenFiles)) ?? []
        return projects.flatMap { p in
            ((try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .compactMap { load($0) }
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    func isArchived(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(archiveRoot.standardizedFileURL.path + "/")
    }

    /// Moves a call into the archive under its project's name.
    @discardableResult
    func archive(_ url: URL) throws -> URL {
        let project = (try? ContractIO.load(MeetingFile.self, from: url.appendingPathComponent("meeting.json")))?.project
            ?? url.deletingLastPathComponent().lastPathComponent
        return try place(url, in: archiveRoot.appendingPathComponent(project))
    }

    /// Back from the archive into its project (recreated if it is gone).
    @discardableResult
    func restore(_ url: URL) throws -> URL {
        let project = (try? ContractIO.load(MeetingFile.self, from: url.appendingPathComponent("meeting.json")))?.project
            ?? url.deletingLastPathComponent().lastPathComponent
        return try place(url, in: root.appendingPathComponent(project))
    }

    /// Irreversible: the folder (audio, transcript, summary, chat) is removed, not moved to the Trash.
    func deletePermanently(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    private func place(_ url: URL, in target: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        var dest = target.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = target.appendingPathComponent("\(url.lastPathComponent) (\(n))")
            n += 1
        }
        try fm.moveItem(at: url, to: dest)
        return dest
    }

    /// Saves the user's title and note; blank text clears the field (the topic shows again).
    func rename(_ url: URL, title: String, description: String) throws {
        try update(url) { m in
            m.title = title.nonEmpty
            m.description = description.nonEmpty
        }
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
        if url.isSameFolder(recordingDir) { return .recording }
        guard let m = meeting else { return .failed("meeting.json") }
        if m.endedAt == nil { return isInterrupted ? .interrupted : .interruptedOrRecording }
        guard let st = status else { return .queued }
        if let f = st.failed { return .failed(f.step) }
        if let step = st.firstPending {
            guard let s = st.steps[step], s.state == .running else { return .queued }
            return .processing(StepNames.label(step, progress: s.progress))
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
    static let all = ["Організатор", "Розробник", "TL", "PM", "Дизайнер", "QA", "Аналітик", "Клієнт", "Інше"]
}

extension MeetingStore {
    /// Marks the chosen speakers confirmed, teaches the project roster, and relabels the written texts
    /// (names and roles only — no transcription, no LLM; the pipeline re-renders and re-sends the PDFs).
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
        enqueue(dir, PipelineRunner.relabel)
    }
}

extension MeetingStore {
    /// People for the «Хто це?» dropdown: the project roster plus every name already recognised in the
    /// project's meetings (not the owner), most frequent first. A roster role wins over a guessed one.
    func knownPeople(in project: String, projects: ProjectStore, people: [Teammate] = []) -> [Person] {
        var count: [String: Int] = [:]
        var best: [String: Person] = [:]
        func add(_ p: Person, rosterRole: Bool) {
            let key = p.name.lowercased()
            count[key, default: 0] += 1
            if var existing = best[key] {
                if existing.role == nil || rosterRole, let role = p.role { existing.role = role }
                // Meeting order is not stable within a minute, so pick the spelling deterministically:
                // a capitalised name beats a lowercase slip of the same person.
                if existing.name.first?.isLowercase == true, p.name.first?.isUppercase == true { existing.name = p.name }
                best[key] = existing
            } else {
                best[key] = p
            }
        }
        for p in projects.project(named: project)?.file?.people ?? [] { add(p, rosterRole: true) }
        // The directory: everyone known in any project, with their default role (a project role wins).
        for t in people where best[t.name.lowercased()] == nil { add(Person(name: t.name, role: t.role), rosterRole: false) }
        for ref in meetings(in: project) {
            let file = try? ContractIO.load(SpeakersFile.self, from: ref.url.appendingPathComponent("speakers.json"))
            for s in file?.speakers ?? [] where s.id != "ME" {
                guard let name = s.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty, !s.isUnknown else { continue }
                add(Person(name: name, role: s.role), rosterRole: false)
            }
        }
        return best.values.sorted {
            let (a, b) = (count[$0.id, default: 0], count[$1.id, default: 0])
            return a != b ? a > b : $0.name.localizedCompare($1.name) == .orderedAscending
        }
    }
}

extension URL {
    /// The same folder however it is spelled: a directory listing adds a trailing slash, `/tmp` is `/private/tmp`.
    /// Never compare call folders with `==`: a recording call once showed «Запис перервано» because of a slash.
    func isSameFolder(_ other: URL?) -> Bool {
        guard let other else { return false }
        return folderKey == other.folderKey
    }

    /// `/private/var/…/x/` → `/var/…/x`: symlinks resolved, no trailing slash, no `/private` (macOS aliases
    /// `/tmp` and `/var` to it, and `resolvingSymlinksInPath` strips it only for paths that exist).
    var folderKey: String {
        var path = standardizedFileURL.resolvingSymlinksInPath().path
        if path.hasPrefix("/private/") { path.removeFirst("/private".count) }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

extension String {
    /// The trimmed text, or nil when nothing is left.
    var nonEmpty: String? {
        let s = trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

/// The clipboard text that hands a call to an AI session as reference: paths, not pasted content.
enum AIHandoff {
    enum Kind: CaseIterable { case full, summaryOnly, pathsOnly
        var title: String { [.full: "Вижимка + розмова", .summaryOnly: "Лише вижимка", .pathsOnly: "Лише шляхи"][self]! }
    }

    static func text(for ref: MeetingRef, people: [String], kind: Kind = .full) -> String {
        let summary = ref.url.appendingPathComponent("summary.md").path
        let transcript = ref.url.appendingPathComponent("transcript-clean.md").path
        // My comments as a file reference too: the file stays current after the prompt is pasted.
        let hasNotes = !(ref.notes?.comments.isEmpty ?? true) || !(ref.notes?.doneTasks ?? []).isEmpty
        let notesPath = NotesStore.url(ref.url).path
        if kind == .pathsOnly {
            return (["`\(summary)`", "`\(transcript)`"] + (hasNotes ? ["`\(notesPath)`"] : [])).joined(separator: "\n")
        }
        let m = ref.meeting
        let facts = [m?.project, m.map { String($0.startedAt.prefix(10)) },
                     people.isEmpty ? nil : "учасники: " + people.joined(separator: ", ")].compactMap { $0 }
        var lines = ["Візьми як референс до задачі дзвінок «\(ref.subtitle ?? ref.title)» (\(facts.joined(separator: ", ")))."]
        if let note = m?.description?.nonEmpty { lines.append("Мій опис дзвінка: \(note)") }
        if let notes = ref.notes, kind != .pathsOnly {
            lines.append("Статус: \(notes.status.menuTitle).")
            let comments = notes.comments.compactMap { e in e.text.map { "- \(String(e.at.prefix(16)).replacingOccurrences(of: "T", with: " ")): \($0)" } }
            if !comments.isEmpty { lines.append("Мої замітки:\n" + comments.joined(separator: "\n")) }
            let done = ref.tasks.filter { notes.isDone($0) }.map(\.title)
            if !done.isEmpty { lines.append("Уже зроблено (не бери в роботу): " + done.joined(separator: "; ") + ".") }
        }
        lines.append("Вижимка: `\(summary)`")
        if hasNotes {
            lines.append("Мої коментарі до дзвінка: `\(notesPath)` (коментарі — `entries[].text`, зроблені задачі — `doneTasks`).")
        }
        if kind == .full {
            lines.append("Повна розмова: `\(transcript)`")
            lines.append("Спершу прочитай вижимку; у повну розмову йди за цитатами й деталями.")
            lines.append("Задачі — у розділі «Задачі» вижимки; візьми ту, яку я назву.")
        } else {
            lines.append("Прочитай вижимку.")
        }
        return lines.joined(separator: "\n")
    }
}
