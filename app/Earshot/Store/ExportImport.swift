import Foundation

/// `earshot-export.json` at the root of an export zip.
struct ExportManifest: Codable, Hashable {
    static let fileName = "earshot-export.json"
    var version = 1
    var app = "earshot"
    var exportedAt: String
    var scope: String
    var includesPrivate: Bool
    var calls: [Entry]

    struct Entry: Codable, Hashable {
        /// `Project/Call`, relative to the zip root (or to `.archive/` when archived).
        var path: String
        var project: String
        var archived: Bool
    }
}

/// What to export: one call, a project (with its archived calls), or everything.
enum ExportScope: Hashable, Identifiable {
    case call(URL)
    case project(String)
    case all

    var id: String {
        switch self {
        case let .call(url): "call:" + url.path
        case let .project(name): "project:" + name
        case .all: "all"
        }
    }

    var key: String {
        switch self {
        case .call: "call"
        case .project: "project"
        case .all: "all"
        }
    }
}

struct TransferError: Error, LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Export and import of calls as a zip with the meetings-root layout inside. File work only, off the main actor.
enum ExportImport {
    struct Call: Hashable {
        var url: URL
        var project: String
        var archived: Bool
    }

    struct Skipped: Hashable {
        var name: String
        var reason: String
    }

    struct ExportPlan {
        var calls: [Call] = []
        var skipped: [Skipped] = []
        var bytes: Int64 = 0
        var projects: Set<String> { Set(calls.map(\.project)) }
    }

    /// Files that never travel: pipeline leftovers, raw CAF (the M4A is there), PDFs (the app never reads them).
    nonisolated static func isExcluded(_ relative: String) -> Bool {
        let name = (relative as NSString).lastPathComponent
        if relative == "work/chunks" || relative.hasPrefix("work/chunks/") { return true }
        if relative == "work/pipeline.lock" || relative == "work/pipeline.log" { return true }
        if name == ".DS_Store" { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "caf" || ext == "pdf"
    }

    /// The owner's own files: notes, board status, chats. They travel only when asked.
    nonisolated static func isPrivate(_ relative: String) -> Bool {
        relative == NotesStore.fileName || relative == "work/chat.json"
    }

    // MARK: export

    /// Which calls of the scope go into the zip. `busy` = recorded, processed or queued right now.
    nonisolated static func plan(_ scope: ExportScope, root: URL, busy: (URL) -> Bool) -> ExportPlan {
        var candidates: [Call] = []
        let archive = root.appendingPathComponent(".archive")
        func calls(in dir: URL, project: String, archived: Bool) -> [Call] {
            subdirectories(dir).filter { fileExists($0.appendingPathComponent("meeting.json")) }
                .map { Call(url: $0, project: project, archived: archived) }
        }
        switch scope {
        case let .call(url):
            let archived = url.standardizedFileURL.path.hasPrefix(archive.standardizedFileURL.path + "/")
            candidates = [Call(url: url, project: url.deletingLastPathComponent().lastPathComponent, archived: archived)]
        case let .project(name):
            candidates = calls(in: root.appendingPathComponent(name), project: name, archived: false)
                + calls(in: archive.appendingPathComponent(name), project: name, archived: true)
        case .all:
            for p in subdirectories(root) {
                candidates += calls(in: p, project: p.lastPathComponent, archived: false)
            }
            for p in subdirectories(archive) {
                candidates += calls(in: p, project: p.lastPathComponent, archived: true)
            }
        }
        var plan = ExportPlan()
        for call in candidates.sorted(by: { $0.url.path < $1.url.path }) {
            let name = call.url.lastPathComponent
            if busy(call.url) {
                plan.skipped.append(Skipped(name: name, reason: "пишеться або обробляється"))
            } else if !isDone(call.url) {
                plan.skipped.append(Skipped(name: name, reason: "ще не оброблений"))
            } else {
                plan.calls.append(call)
                plan.bytes += files(of: call.url, includePrivate: true).reduce(0) { $0 + size($1.url) }
            }
        }
        return plan
    }

    /// Writes the zip. Builds a staging folder of APFS clones next to the system temp, then zips it with `ditto`.
    nonisolated static func export(_ plan: ExportPlan, scope: ExportScope, root: URL, includePrivate: Bool,
                                   to zip: URL) throws {
        guard !plan.calls.isEmpty else { throw TransferError("Нема оброблених дзвінків для експорту.") }
        let fm = FileManager.default
        let stage = fm.temporaryDirectory.appendingPathComponent("earshot-export-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stage) }
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)

        var entries: [ExportManifest.Entry] = []
        var names: Set<String> = []
        for call in plan.calls {
            let base = call.archived ? stage.appendingPathComponent(".archive") : stage
            let dest = base.appendingPathComponent(call.project).appendingPathComponent(call.url.lastPathComponent)
            for file in files(of: call.url, includePrivate: includePrivate) {
                let target = dest.appendingPathComponent(file.relative)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: file.url, to: target)
            }
            entries.append(.init(path: "\(call.project)/\(call.url.lastPathComponent)", project: call.project,
                                 archived: call.archived))
            names.formUnion(speakerNames(call.url))
        }
        // Project files once per project: look and people always, the project chat only with private files.
        for project in plan.projects {
            let src = root.appendingPathComponent(project)
            let dest = stage.appendingPathComponent(project)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            // The project chat belongs to the whole project, never to a one-call export.
            let files = includePrivate && scope.key != "call" ? ["project.json", "chat.json"] : ["project.json"]
            for f in files where fileExists(src.appendingPathComponent(f)) {
                try fm.copyItem(at: src.appendingPathComponent(f), to: dest.appendingPathComponent(f))
            }
        }
        // Only the people of these calls: a one-call export never carries the whole directory.
        let people = PeopleStore.load(root: root).filter { p in names.contains { p.matches($0) } }
        if !people.isEmpty {
            try ContractIO.save(PeopleFile(people: people), to: stage.appendingPathComponent("people.json"))
        }
        let manifest = ExportManifest(exportedAt: ISODate.string(), scope: scope.key, includesPrivate: includePrivate,
                                      calls: entries)
        try ContractIO.save(manifest, to: stage.appendingPathComponent(ExportManifest.fileName))

        let tmpZip = fm.temporaryDirectory.appendingPathComponent("earshot-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at: tmpZip) }
        try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", stage.path, tmpZip.path])
        if fm.fileExists(atPath: zip.path) { try fm.removeItem(at: zip) }
        try fm.moveItem(at: tmpZip, to: zip)
    }

    // MARK: import

    struct ImportCall: Hashable {
        var entry: ExportManifest.Entry
        var source: URL
        /// nil = imported; otherwise why it is skipped.
        var skip: String?
    }

    struct ImportPlan {
        var manifest: ExportManifest
        /// The unpacked zip; removed by `discard()` or after `apply`.
        var folder: URL
        var calls: [ImportCall]
        /// Projects that do not exist yet.
        var newProjects: Set<String>
        var toImport: [ImportCall] { calls.filter { $0.skip == nil } }
        var skipped: [ImportCall] { calls.filter { $0.skip != nil } }

        func discard() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
    }

    struct ImportReport: Hashable {
        var imported: Int
        var skipped: Int
        var newProjects: [String]
        /// Projects that received calls, the one with the most first.
        var projects: [String] = []
    }

    /// Unpacks and checks the zip, then decides call by call. Nothing is written to `root`.
    nonisolated static func inspect(_ zip: URL, root: URL) throws -> ImportPlan {
        let fm = FileManager.default
        // Zip slip: an absolute path or a `..` component could land outside the temp folder.
        let listing = try run("/usr/bin/zipinfo", ["-1", zip.path])
        for line in listing.split(separator: "\n").map(String.init) {
            if line.hasPrefix("/") || line.split(separator: "/").contains("..") {
                throw TransferError("Архів містить небезпечний шлях: \(line)")
            }
        }
        let work = fm.temporaryDirectory.appendingPathComponent("earshot-import-\(UUID().uuidString)")
        let folder = work.appendingPathComponent("zip")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try run("/usr/bin/ditto", ["-x", "-k", "--noqtn", zip.path, folder.path])
            try rejectLinks(in: folder)
            let manifestURL = folder.appendingPathComponent(ExportManifest.fileName)
            guard fileExists(manifestURL),
                  let manifest = try? JSONDecoder().decode(ExportManifest.self, from: Data(contentsOf: manifestURL)),
                  manifest.app == "earshot"
            else { throw TransferError("Це не архів EarShot: нема \(ExportManifest.fileName).") }
            guard manifest.version == 1 else {
                throw TransferError("Архів з новішої версії EarShot (формат \(manifest.version)). Онови апку.")
            }
            let archive = root.appendingPathComponent(".archive")
            var calls: [ImportCall] = []
            var seen: Set<String> = []
            for entry in manifest.calls {
                let parts = entry.path.split(separator: "/").map(String.init)
                let source = (entry.archived ? folder.appendingPathComponent(".archive") : folder)
                    .appendingPathComponent(entry.path)
                var skip: String?
                if parts.count != 2 || parts[0] != entry.project || ProjectStore.cleanName(entry.project) != entry.project
                    || parts[1].hasPrefix(".") || !seen.insert(entry.path).inserted {
                    skip = "пошкоджений запис"
                } else if !fileExists(source.appendingPathComponent("meeting.json")) {
                    skip = "нема в архіві"
                } else if !isDone(source) {
                    skip = "не оброблений"
                } else if fileExists(root.appendingPathComponent(entry.path))
                            || fileExists(archive.appendingPathComponent(entry.path)) {
                    skip = "вже є"
                }
                calls.append(ImportCall(entry: entry, source: source, skip: skip))
            }
            let wanted = Set(calls.filter { $0.skip == nil }.map(\.entry.project))
            let newProjects = wanted.filter {
                $0 != ProjectStore.inbox && !fileExists(root.appendingPathComponent($0).appendingPathComponent("project.json"))
            }
            return ImportPlan(manifest: manifest, folder: folder, calls: calls, newProjects: newProjects)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    /// Moves the new calls into `root` and merges project and people files; local data always wins.
    nonisolated static func apply(_ plan: ImportPlan, root: URL) throws -> ImportReport {
        let fm = FileManager.default
        defer { plan.discard() }
        let archive = root.appendingPathComponent(".archive")
        var imported = 0
        var perProject: [String: Int] = [:]
        for call in plan.toImport {
            let project = call.entry.project
            try mergeProject(project, from: plan.folder.appendingPathComponent(project), into: root)
            let parent = (call.entry.archived ? archive : root).appendingPathComponent(project)
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let dest = parent.appendingPathComponent(call.source.lastPathComponent)
            guard !fm.fileExists(atPath: dest.path) else { continue }   // appeared since inspect
            try fm.moveItem(at: call.source, to: dest)
            // The folder it lands in is the truth; meeting.json must agree.
            let file = dest.appendingPathComponent("meeting.json")
            if var m = try? ContractIO.load(MeetingFile.self, from: file), m.project != project {
                m.project = project
                try? ContractIO.save(m, to: file)
            }
            imported += 1
            perProject[project, default: 0] += 1
        }
        if imported > 0 { try mergePeople(from: plan.folder, into: root) }
        let projects = perProject.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        return ImportReport(imported: imported, skipped: plan.skipped.count, newProjects: plan.newProjects.sorted(),
                            projects: projects)
    }

    private nonisolated static func mergeProject(_ project: String, from src: URL, into root: URL) throws {
        let fm = FileManager.default
        let dir = root.appendingPathComponent(project)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let local = dir.appendingPathComponent("project.json")
        let incoming = try? ContractIO.load(ProjectFile.self, from: src.appendingPathComponent("project.json"))
        if project != ProjectStore.inbox {
            if var file = try? ContractIO.load(ProjectFile.self, from: local) {
                let missing = (incoming?.people ?? []).filter { p in !file.people.contains { $0.id == p.id } }
                if !missing.isEmpty {
                    file.people += missing
                    try ContractIO.save(file, to: local)
                }
            } else if !fm.fileExists(atPath: local.path) {
                var file = incoming ?? ProjectFile(name: project)
                file.name = project
                file.lastBundleIds = []   // which call app opens this project is a per-Mac habit
                try ContractIO.save(file, to: local)
            }
        }
        let chat = src.appendingPathComponent("chat.json")
        let localChat = dir.appendingPathComponent("chat.json")
        if fileExists(chat), !fm.fileExists(atPath: localChat.path) { try? fm.copyItem(at: chat, to: localChat) }
    }

    private nonisolated static func mergePeople(from folder: URL, into root: URL) throws {
        let incoming = PeopleStore.load(root: folder)
        guard !incoming.isEmpty else { return }
        var local = PeopleStore.load(root: root)
        let missing = incoming.filter { p in !local.contains { $0.matches(p.name) || p.aliases.contains(where: $0.matches) } }
        guard !missing.isEmpty else { return }
        local += missing
        try ContractIO.save(PeopleFile(people: local), to: root.appendingPathComponent("people.json"))
    }

    // MARK: helpers

    nonisolated static func isDone(_ call: URL) -> Bool {
        (try? ContractIO.load(StatusFile.self, from: call.appendingPathComponent("status.json")))?.isDone ?? false
    }

    /// Regular files of a call folder that travel, with their path relative to the folder.
    nonisolated static func files(of call: URL, includePrivate: Bool) -> [(url: URL, relative: String)] {
        let base = call.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard let walker = FileManager.default.enumerator(at: call.resolvingSymlinksInPath(),
                                                          includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var out: [(URL, String)] = []
        for case let url as URL in walker {
            let full = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard full.hasPrefix(base) else { continue }
            let relative = String(full.dropFirst(base.count))
            if isExcluded(relative) {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { walker.skipDescendants() }
                continue
            }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            if !includePrivate, isPrivate(relative) { continue }
            out.append((url, relative))
        }
        return out
    }

    private nonisolated static func speakerNames(_ call: URL) -> [String] {
        let file = try? ContractIO.load(SpeakersFile.self, from: call.appendingPathComponent("speakers.json"))
        return (file?.speakers ?? []).compactMap { $0.name?.nonEmpty }
    }

    private nonisolated static func rejectLinks(in folder: URL) throws {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return }
        for case let url as URL in walker where (try? url.resourceValues(forKeys: Set(keys)))?.isSymbolicLink == true {
            throw TransferError("Архів містить посилання (symlink): \(url.lastPathComponent). Імпорт скасовано.")
        }
    }

    private nonisolated static func subdirectories(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                       options: .skipsHiddenFiles)) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    }

    private nonisolated static func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private nonisolated static func size(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }

    @discardableResult
    private nonisolated static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        // Read before waiting: a full pipe would block the child forever.
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let message = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw TransferError("\((tool as NSString).lastPathComponent): \(message.isEmpty ? "код \(p.terminationStatus)" : message)")
        }
        return String(decoding: data, as: UTF8.self)
    }
}
