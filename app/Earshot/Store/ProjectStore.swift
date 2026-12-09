import Foundation
import Observation

struct Project: Identifiable, Hashable {
    var name: String
    var url: URL
    var file: ProjectFile?
    var meetingCount: Int
    var id: String { name }
    var isInbox: Bool { name == ProjectStore.inbox }
}

/// Projects are the folders under the meetings root; `project.json` holds the roster.
@MainActor @Observable
final class ProjectStore {
    nonisolated static let inbox = "Inbox"
    /// The compact layout's «Усі» entry: every project's calls in one list.
    nonisolated static let all = "\u{0}all"
    /// The archive view: calls moved to `<root>/.archive/<Project>/`.
    nonisolated static let archive = "\u{0}archive"
    var root: URL { didSet { reload() } }
    private(set) var projects: [Project] = []

    init(root: URL) {
        self.root = root
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        projects = dirs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { url in
                let file = try? ContractIO.load(ProjectFile.self, from: url.appendingPathComponent("project.json"))
                let count = ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                    .filter { fm.fileExists(atPath: $0.appendingPathComponent("meeting.json").path) }.count
                return Project(name: url.lastPathComponent, url: url, file: file, meetingCount: count)
            }
            .sorted { ($0.isInbox ? 1 : 0, $0.name.lowercased()) < ($1.isInbox ? 1 : 0, $1.name.lowercased()) }
    }

    func project(named name: String) -> Project? { projects.first { $0.name == name } }

    /// A folder-safe project name, or nil when nothing usable is left.
    nonisolated static func cleanName(_ name: String) -> String? {
        var clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        // A leading dot hides the folder (and «..» escapes the root): such a project would vanish.
        while clean.hasPrefix(".") { clean.removeFirst() }
        return clean.isEmpty ? nil : clean
    }

    struct RenameError: Error, LocalizedError {
        let errorDescription: String?
    }

    /// Renames a project everywhere its name lives: the folder, `project.json`, every call's `meeting.json`
    /// (restore from the archive goes by it), and the project's folder in the archive. Returns the new name.
    /// The caller must make sure nothing in the project is being recorded or processed.
    @discardableResult
    func rename(_ old: String, to newName: String) throws -> String {
        guard old != Self.inbox else { throw RenameError(errorDescription: "Inbox перейменувати не можна.") }
        guard let new = Self.cleanName(newName) else { throw RenameError(errorDescription: "Назва порожня.") }
        guard new != old else { return old }
        guard new != Self.inbox else { throw RenameError(errorDescription: "Назва «Inbox» зарезервована.") }
        let caseOnly = new.lowercased() == old.lowercased()
        if !caseOnly, projects.contains(where: { $0.name.lowercased() == new.lowercased() }) {
            throw RenameError(errorDescription: "Проєкт «\(new)» уже є.")
        }
        let fm = FileManager.default
        let from = root.appendingPathComponent(old), to = root.appendingPathComponent(new)
        guard fm.fileExists(atPath: from.path) else { throw RenameError(errorDescription: "Папки «\(old)» нема.") }
        try Self.move(from, to: to, caseOnly: caseOnly)

        try? update(new) { $0.name = new }
        Self.retag(callsIn: to, project: new)
        // Archived calls of the project: their folder follows, and their meeting.json too.
        let archive = root.appendingPathComponent(".archive")
        let oldArchive = archive.appendingPathComponent(old), newArchive = archive.appendingPathComponent(new)
        if fm.fileExists(atPath: oldArchive.path) {
            if caseOnly || !fm.fileExists(atPath: newArchive.path) {
                try? Self.move(oldArchive, to: newArchive, caseOnly: caseOnly)
            } else {
                // An archive folder with the new name already exists: move the calls in one by one.
                for call in (try? fm.contentsOfDirectory(at: oldArchive, includingPropertiesForKeys: nil)) ?? [] {
                    var dest = newArchive.appendingPathComponent(call.lastPathComponent)
                    var n = 2
                    while fm.fileExists(atPath: dest.path) {
                        dest = newArchive.appendingPathComponent("\(call.lastPathComponent) (\(n))")
                        n += 1
                    }
                    try? fm.moveItem(at: call, to: dest)
                }
                try? fm.removeItem(at: oldArchive)   // only succeeds once it is empty
            }
            Self.retag(callsIn: fm.fileExists(atPath: newArchive.path) ? newArchive : oldArchive, project: new)
        }
        reload()
        return new
    }

    /// A rename that only changes letter case needs a detour on a case-insensitive volume.
    private nonisolated static func move(_ from: URL, to: URL, caseOnly: Bool) throws {
        let fm = FileManager.default
        if caseOnly {
            let temp = from.deletingLastPathComponent().appendingPathComponent(".rename-\(UUID().uuidString)")
            try fm.moveItem(at: from, to: temp)
            do { try fm.moveItem(at: temp, to: to) } catch { try? fm.moveItem(at: temp, to: from); throw error }
        } else {
            try fm.moveItem(at: from, to: to)
        }
    }

    /// Points every call folder's `meeting.json` at the project; an unreadable file is left alone.
    private nonisolated static func retag(callsIn dir: URL, project: String) {
        let calls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for call in calls {
            let file = call.appendingPathComponent("meeting.json")
            guard var m = try? ContractIO.load(MeetingFile.self, from: file), m.project != project else { continue }
            m.project = project
            try? ContractIO.save(m, to: file)
        }
    }

    @discardableResult
    func create(name: String) throws -> URL {
        guard let clean = Self.cleanName(name) else { throw UnreadableFile(path: name) }
        let url = root.appendingPathComponent(clean)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let file = url.appendingPathComponent("project.json")
        if !FileManager.default.fileExists(atPath: file.path), clean != Self.inbox {
            try ContractIO.save(ProjectFile(name: clean), to: file)
        }
        reload()
        return url
    }

    /// Adds a person, or updates the role of the person with the same name (case-insensitive).
    func addPerson(_ person: Person, to projectName: String) throws {
        try update(projectName) { file in
            if let i = file.people.firstIndex(where: { $0.id == person.id }) {
                if let role = person.role { file.people[i].role = role }
            } else {
                file.people.append(person)
            }
        }
    }

    /// «Інше обличчя»: the next face for this person, remembered in the project roster.
    func cycleAvatar(for name: String, in projectName: String, current: Int) throws {
        try setAvatar((current + 1) % Avatars.count, for: name, in: projectName)
    }

    /// The face chosen for a person in this project; nil goes back to the face from the name.
    func setAvatar(_ index: Int?, for name: String, in projectName: String) throws {
        let key = Avatars.key(name)
        try update(projectName) { file in
            if let i = file.people.firstIndex(where: { Avatars.key($0.name) == key }) {
                file.people[i].avatar = index
            } else if let index {
                file.people.append(Person(name: name.trimmingCharacters(in: .whitespaces), role: nil, avatar: index))
            }
        }
    }

    func setLook(icon: String?, color: String?, for projectName: String) throws {
        try update(projectName) { file in
            file.icon = icon
            file.color = color
        }
    }

    func rememberBundleId(_ bundleId: String, for projectName: String) throws {
        guard !bundleId.isEmpty else { return }
        try update(projectName) { file in
            file.lastBundleIds.removeAll { $0 == bundleId }
            file.lastBundleIds.insert(bundleId, at: 0)
        }
    }

    /// The project last used with this app, for the record prompt's preselection.
    func lastProject(for bundleId: String) -> String? {
        projects.first { $0.file?.lastBundleIds.first == bundleId }?.name
            ?? projects.first { $0.file?.lastBundleIds.contains(bundleId) == true }?.name
    }

    private func update(_ projectName: String, _ change: (inout ProjectFile) -> Void) throws {
        let url = root.appendingPathComponent(projectName).appendingPathComponent("project.json")
        var file: ProjectFile
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                file = try ContractIO.load(ProjectFile.self, from: url)
            } catch {
                // Never rebuild an unreadable roster from scratch: that would wipe people, icon and colour.
                let bak = url.appendingPathExtension("bak")
                try? FileManager.default.removeItem(at: bak)
                try? FileManager.default.copyItem(at: url, to: bak)
                throw UnreadableFile(path: url.path)
            }
        } else {
            file = ProjectFile(name: projectName)
        }
        change(&file)
        try ContractIO.save(file, to: url)
        reload()
    }
}
