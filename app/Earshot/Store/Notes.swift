import Foundation

/// Where a call stands for its owner: has it been worked through yet.
enum CallStatus: String, Codable, CaseIterable, Identifiable {
    case todo, doing, done
    var id: String { rawValue }
    var title: String { [.todo: "TODO", .doing: "IN PROGRESS", .done: "DONE"][self]! }
    var menuTitle: String { [.todo: "Треба опрацювати", .doing: "В роботі", .done: "Опрацьовано"][self]! }
    var symbol: String { [.todo: "circle", .doing: "circle.lefthalf.filled", .done: "checkmark.circle.fill"][self]! }
}

/// One line of a call's notes feed: a comment, or a status change (`from` / `to`).
struct NoteEntry: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var at: String
    var text: String?
    var from: CallStatus?
    var to: CallStatus?

    var isStatusChange: Bool { to != nil }
    var date: Date? { ISODate.date(at) }
}

/// `<call>/notes.json`: the owner's status and comments. Written only by the app; the pipeline reads it.
struct NotesFile: VersionedContract, Hashable {
    var version = ContractIO.version
    var status: CallStatus = .todo
    var entries: [NoteEntry] = []

    var comments: [NoteEntry] { entries.filter { !$0.isStatusChange } }
}

/// Reads and writes `notes.json`. A missing file means TODO with no notes.
enum NotesStore {
    static let fileName = "notes.json"

    static func url(_ call: URL) -> URL { call.appendingPathComponent(fileName) }

    static func load(_ call: URL) -> NotesFile? {
        try? ContractIO.load(NotesFile.self, from: url(call))
    }

    /// Loads for a change. An unreadable file is kept aside as `.bak` instead of being overwritten silently.
    private static func loadForEdit(_ call: URL) -> NotesFile {
        let file = url(call)
        guard FileManager.default.fileExists(atPath: file.path) else { return NotesFile() }
        if let notes = load(call) { return notes }
        let backup = file.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: file, to: backup)
        return NotesFile()
    }

    private static func edit(_ call: URL, _ change: (inout NotesFile) -> Void) throws -> NotesFile {
        var notes = loadForEdit(call)
        change(&notes)
        try ContractIO.save(notes, to: url(call))
        return notes
    }

    /// Sets the status and logs the change in the feed. Setting the same status again writes nothing.
    @discardableResult
    static func setStatus(_ status: CallStatus, for call: URL, at date: Date = Date()) throws -> NotesFile {
        let current = loadForEdit(call)
        guard current.status != status else { return current }
        return try edit(call) { n in
            n.entries.append(NoteEntry(at: ISODate.string(date), from: n.status, to: status))
            n.status = status
        }
    }

    @discardableResult
    static func add(_ text: String, to call: URL, at date: Date = Date()) throws -> NotesFile? {
        guard let text = text.nonEmpty else { return nil }
        return try edit(call) { $0.entries.append(NoteEntry(at: ISODate.string(date), text: text)) }
    }

    /// Blank text deletes the comment.
    @discardableResult
    static func update(_ id: String, text: String, in call: URL) throws -> NotesFile {
        try edit(call) { n in
            guard let i = n.entries.firstIndex(where: { $0.id == id && !$0.isStatusChange }) else { return }
            if let text = text.nonEmpty { n.entries[i].text = text } else { n.entries.remove(at: i) }
        }
    }

    @discardableResult
    static func delete(_ id: String, in call: URL) throws -> NotesFile {
        try edit(call) { $0.entries.removeAll { $0.id == id } }
    }
}
