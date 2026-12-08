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

    @discardableResult
    func create(name: String) throws -> URL {
        var clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        // A leading dot hides the folder (and «..» escapes the root): such a project would vanish.
        while clean.hasPrefix(".") { clean.removeFirst() }
        guard !clean.isEmpty else { throw UnreadableFile(path: name) }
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
