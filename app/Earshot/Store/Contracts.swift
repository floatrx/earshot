import Foundation

// Codable mirrors of the JSON files shared with the pipeline (§ File contracts, version 1).

enum ContractError: Error, LocalizedError {
    case unsupportedVersion(file: String, version: Int)
    var errorDescription: String? {
        switch self {
        case let .unsupportedVersion(file, version): "\(file): unsupported version \(version)"
        }
    }
}

protocol VersionedContract: Codable { var version: Int { get } }

enum ContractIO {
    static let version = 1

    static func load<T: VersionedContract>(_ type: T.Type, from url: URL) throws -> T {
        let value = try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        guard value.version == version else {
            throw ContractError.unsupportedVersion(file: url.lastPathComponent, version: value.version)
        }
        return value
    }

    /// Atomic write, pretty-printed, keys sorted, no escaped slashes or Unicode.
    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

struct Person: Codable, Hashable, Identifiable {
    var name: String
    var role: String?
    var note: String = ""
    /// A face index chosen with «Інше обличчя»; wins over the name hash.
    var avatar: Int?
    var id: String { name.lowercased() }

    init(name: String, role: String?, note: String = "", avatar: Int? = nil) {
        self.name = name; self.role = role; self.note = note; self.avatar = avatar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        avatar = try c.decodeIfPresent(Int.self, forKey: .avatar)
    }
}

/// One person in `<meetings root>/people.json`: the same face and default role in every project.
struct Teammate: Codable, Hashable, Identifiable {
    var name: String
    var avatar: Int?
    var role: String?
    var aliases: [String] = []
    var id: String { Avatars.key(name) }

    func matches(_ other: String) -> Bool {
        let key = Avatars.key(other)
        return key == id || aliases.contains { Avatars.key($0) == key }
    }

    init(name: String, avatar: Int? = nil, role: String? = nil, aliases: [String] = []) {
        self.name = name; self.avatar = avatar; self.role = role; self.aliases = aliases
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        avatar = try c.decodeIfPresent(Int.self, forKey: .avatar)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }
}

struct PeopleFile: VersionedContract, Hashable {
    var version = 1
    var people: [Teammate] = []
}

struct ProjectFile: VersionedContract, Hashable {
    var version = 1
    var name: String
    var people: [Person] = []
    var lastBundleIds: [String] = []
    /// An SF Symbol name for the sidebar; nil → a folder.
    var icon: String?
    /// A key of `ProjectLook.colors`; nil → the accent colour.
    var color: String?
}

enum MeetingMode: String, Codable, Hashable { case call, manual, `import` }

struct MeetingFile: VersionedContract, Hashable {
    var version = 1
    var project: String
    var appName: String
    var bundleId: String
    var mode: MeetingMode
    var startedAt: String
    var endedAt: String?
    var tracks: [String: String]
    var trackStartOffsets: [String: Double]
    var ownerName: String
    /// Set by the user; wins over `topic`.
    var title: String?
    /// The user's note about the call; context for the summary.
    var description: String?
    /// Taken from the summary's title by the pipeline.
    var topic: String?
    /// Seconds from the start that the owner bookmarked as important while recording (⌃⌥B).
    var marks: [Double]?
}

struct Sample: Codable, Hashable {
    var start: Double
    var end: Double
    var text: String
}

struct Speaker: Codable, Hashable, Identifiable {
    static let unknownConfidence = 0.7
    /// Shorter is a diarization blip, not a participant to name (same rule as the pipeline).
    static let minTalkSeconds = 3.0
    var id: String
    var source: String
    var name: String?
    var role: String?
    var confidence: Double
    var confirmed: Bool
    var talkSeconds: Double
    var samples: [Sample] = []

    var isUnknown: Bool { !confirmed && confidence < Self.unknownConfidence && talkSeconds >= Self.minTalkSeconds }

    /// Writes `null` for missing name/role: the pipeline's strict loader requires every key.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(source, forKey: .source)
        try c.encode(name, forKey: .name)
        try c.encode(role, forKey: .role)
        try c.encode(confidence, forKey: .confidence)
        try c.encode(confirmed, forKey: .confirmed)
        try c.encode(talkSeconds, forKey: .talkSeconds)
        try c.encode(samples, forKey: .samples)
    }
}

struct SpeakersFile: VersionedContract, Hashable {
    var version = 1
    var speakers: [Speaker]
}

enum StepState: String, Codable { case pending, running, done, failed }

struct StepStatus: Codable, Hashable {
    var state: StepState
    var at: String?
    var error: String?
    var retryable: Bool?
    var skipped: Bool?
    /// Chunks transcribed so far; written by the transcribe step only.
    var progress: StepProgress?
}

struct StepProgress: Codable, Hashable {
    var done: Int
    var total: Int
}

/// Human names of the pipeline steps, for chips and the menu.
enum StepNames {
    static func label(_ step: String, progress: StepProgress? = nil) -> String {
        let name = [
            "encode": "Підготовка аудіо", "transcribe": "Розпізнавання", "merge": "Зведення доріжок",
            "clean": "Імена й чистка", "summary": "Вижимка", "render": "PDF", "telegram": "Telegram",
        ][step] ?? step
        guard let p = progress, p.total > 0 else { return name }
        return "\(name) \(min(p.done + 1, p.total))/\(p.total)"
    }
}

struct StatusFile: VersionedContract, Hashable {
    static let steps = ["encode", "transcribe", "merge", "clean", "summary", "render", "telegram"]
    var version = 1
    var steps: [String: StepStatus]
    var unknownSpeakers: Int = 0
    var telegramSentVersion: Int = 0

    /// The first step that is not done, in pipeline order.
    var firstPending: String? { Self.steps.first { steps[$0]?.state != .done } }
    var isDone: Bool { firstPending == nil }
    var failed: (step: String, status: StepStatus)? {
        Self.steps.lazy.compactMap { s in self.steps[s].flatMap { $0.state == .failed ? (s, $0) : nil } }.first
    }
}

enum ISODate {
    static func string(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func date(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }
}
