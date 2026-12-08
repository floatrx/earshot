import Foundation
import Observation

/// The people directory, `<meetings root>/people.json`: one face, a default role and aliases per person,
/// shared by every project and read by the pipeline for the PDF faces.
@MainActor @Observable
final class PeopleStore {
    var root: URL { didSet { reload() } }
    private(set) var people: [Teammate] = []

    init(root: URL) {
        self.root = root
        reload()
    }

    private var file: URL { root.appendingPathComponent("people.json") }

    nonisolated static func load(root: URL) -> [Teammate] {
        (try? ContractIO.load(PeopleFile.self, from: root.appendingPathComponent("people.json")))?.people ?? []
    }

    func reload() { people = Self.load(root: root) }

    func find(_ name: String) -> Teammate? { people.first { $0.matches(name) } }

    func face(for name: String, roster: [Person] = []) -> Int { Avatars.face(for: name, people: people, roster: roster) }

    /// The face for a person everywhere; nil goes back to the face from the name. Adds the person if new.
    func setAvatar(_ index: Int?, for name: String) throws {
        try change { list in
            if let i = list.firstIndex(where: { $0.matches(name) }) {
                list[i].avatar = index
            } else if index != nil {
                list.append(Teammate(name: name.trimmingCharacters(in: .whitespaces), avatar: index))
            }
        }
    }

    /// Learns a confirmed speaker: adds a new person, and fills the default role only when it is empty.
    func learn(name: String, role: String?) throws {
        try change { list in
            if let i = list.firstIndex(where: { $0.matches(name) }) {
                if list[i].role == nil { list[i].role = role }
            } else {
                list.append(Teammate(name: name.trimmingCharacters(in: .whitespaces), role: role))
            }
        }
    }

    func save(_ person: Teammate, replacing old: Teammate?) throws {
        try change { list in
            if let old, let i = list.firstIndex(where: { $0.id == old.id }) { list[i] = person } else { list.append(person) }
        }
    }

    func delete(_ person: Teammate) throws {
        try change { list in list.removeAll { $0.id == person.id } }
    }

    /// First run: carry faces chosen per project into the directory (the most recently changed project wins),
    /// and put the owner in, so the list never starts empty.
    func migrateIfNeeded(owner: String) {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        let fm = FileManager.default
        let projects = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .map { $0.appendingPathComponent("project.json") }
            .filter { fm.fileExists(atPath: $0.path) }
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a < b
            }
        var list: [Teammate] = []
        if let owner = owner.nonEmpty { list.append(Teammate(name: owner)) }
        for url in projects {
            for p in (try? ContractIO.load(ProjectFile.self, from: url))?.people ?? [] where p.avatar != nil {
                if let i = list.firstIndex(where: { $0.matches(p.name) }) { list[i].avatar = p.avatar }
                else { list.append(Teammate(name: p.name, avatar: p.avatar)) }
            }
        }
        try? ContractIO.save(PeopleFile(people: list), to: file)
        reload()
    }

    /// The directory for an edit: missing → empty, unreadable → an error (and a `.bak` copy), never a silent wipe.
    private func loadForEdit() throws -> [Teammate] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        do {
            return try ContractIO.load(PeopleFile.self, from: file).people
        } catch {
            let bak = file.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: bak)
            try? FileManager.default.copyItem(at: file, to: bak)
            throw UnreadableFile(path: file.path)
        }
    }

    private func change(_ edit: (inout [Teammate]) -> Void) throws {
        var list = try loadForEdit()
        edit(&list)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ContractIO.save(PeopleFile(people: list), to: file)
        people = list
    }
}

/// A JSON file that exists but cannot be read: edits stop instead of overwriting it.
struct UnreadableFile: Error, LocalizedError {
    let path: String
    var errorDescription: String? { "Не вдалося прочитати \((path as NSString).lastPathComponent) — копія збережена як .bak, файл не змінено." }
}
