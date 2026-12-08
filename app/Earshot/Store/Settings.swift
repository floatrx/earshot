import Foundation
import Observation

enum LLMProvider: String, CaseIterable, Identifiable {
    case auto, claudeCLI = "claude-cli", anthropic, openai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Автоматично"
        case .claudeCLI: "Claude CLI (підписка)"
        case .anthropic: "Anthropic API"
        case .openai: "OpenAI"
        }
    }
}

/// The main window's layout: compact (the project picker sits above the list) or classic (a projects column).
enum WindowLayout: String, CaseIterable, Identifiable {
    case compact, classic
    var id: String { rawValue }
    var title: String { self == .compact ? "Компактна — проєкт у меню над списком" : "Класична — колонка проєктів" }
}

/// When earshot shows a Dock icon (with ⌘-Tab and the app menu).
enum DockIcon: String, CaseIterable, Identifiable {
    case whileWindowOpen, always, never
    var id: String { rawValue }
    var title: String {
        switch self {
        case .whileWindowOpen: "Коли вікно відкрите"
        case .always: "Завжди"
        case .never: "Ніколи (лише меню-бар)"
        }
    }

    /// Regular (Dock icon) or accessory (menu bar only) for the current window state.
    func showsIcon(windowVisible: Bool) -> Bool {
        switch self {
        case .whileWindowOpen: windowVisible
        case .always: true
        case .never: false
        }
    }
}

enum SecretKey: String, CaseIterable {
    case openai, anthropic
    var envName: String { self == .openai ? "OPENAI_API_KEY" : "ANTHROPIC_API_KEY" }
}

/// User settings (UserDefaults) plus keys (Keychain).
@MainActor @Observable
final class AppSettings {
    private let defaults: UserDefaults

    var ownerName: String { didSet { defaults.set(ownerName, forKey: "ownerName") } }
    var meetingsRoot: URL { didSet { defaults.set(meetingsRoot.path, forKey: "meetingsRoot") } }
    var pipelineDir: URL { didSet { defaults.set(pipelineDir.path, forKey: "pipelineDir") } }
    var provider: LLMProvider { didSet { defaults.set(provider.rawValue, forKey: "llmProvider") } }
    var layout: WindowLayout { didSet { defaults.set(layout.rawValue, forKey: "windowLayout") } }
    var chatProvider: ChatProvider { didSet { defaults.set(chatProvider.rawValue, forKey: "chatProvider") } }
    /// Text size of the summary, transcript and quotes, 0.8…1.6 (the slider in Settings).
    var textScale: Double { didSet { defaults.set(textScale, forKey: "textScale") } }
    var dockIcon: DockIcon {
        didSet {
            defaults.set(dockIcon.rawValue, forKey: "dockIcon")
            onDockIconChange?()
        }
    }
    /// Set by the window controller, so a change in Settings applies at once.
    var onDockIconChange: (() -> Void)?
    private(set) var savedKeys: Set<SecretKey> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ownerName = defaults.string(forKey: "ownerName") ?? Self.defaultOwnerName()
        meetingsRoot = defaults.string(forKey: "meetingsRoot").map(URL.init(fileURLWithPath:))
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meetings")
        pipelineDir = defaults.string(forKey: "pipelineDir").map(URL.init(fileURLWithPath:)) ?? Self.defaultPipelineDir()
        provider = LLMProvider(rawValue: defaults.string(forKey: "llmProvider") ?? "") ?? .auto
        layout = WindowLayout(rawValue: defaults.string(forKey: "windowLayout") ?? "") ?? .compact
        chatProvider = ChatProvider(rawValue: defaults.string(forKey: "chatProvider") ?? "") ?? .claude
        let scale = defaults.double(forKey: "textScale")
        textScale = scale > 0 ? min(1.6, max(0.8, scale)) : 1.0
        dockIcon = DockIcon(rawValue: defaults.string(forKey: "dockIcon") ?? "") ?? .whileWindowOpen
        savedKeys = Set(SecretKey.allCases.filter { Keychain.app.read($0.rawValue) != nil })
    }

    static func defaultOwnerName() -> String {
        NSFullUserName().split(separator: " ").first.map(String.init) ?? NSUserName()
    }

    /// The pipeline copied into the app bundle, else the development checkout.
    static func defaultPipelineDir() -> URL {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("pipeline"),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("pyproject.toml").path) {
            return bundled
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/Floatrx/earshot/pipeline")
    }

    static var venvDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/earshot/venv")
    }

    var pipelineIsBundled: Bool {
        Bundle.main.resourceURL.map { pipelineDir.path.hasPrefix($0.path) } ?? false
    }

    /// One-time import of keys from ~/.config/secrets/*.env (the owner's CLI setup) when the Keychain has none.
    func importKeysFromSecretFiles() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/secrets")
        for key in SecretKey.allCases where !savedKeys.contains(key) {
            let file = dir.appendingPathComponent("\(key.rawValue).env")
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let value = EnvFile.value(key.envName, in: text) else { continue }
            try? saveKey(key, value)
        }
    }

    func saveKey(_ key: SecretKey, _ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try Keychain.app.save(trimmed, for: key.rawValue)
        savedKeys.insert(key)
    }

    func deleteKey(_ key: SecretKey) {
        Keychain.app.delete(key.rawValue)
        savedKeys.remove(key)
    }

    /// Environment for `earshot-process`: keys go in env vars, never in arguments.
    func pipelineEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(env["PATH"] ?? "/usr/bin:/bin")"
        env["EARSHOT_MEETINGS_ROOT"] = meetingsRoot.path
        env["EARSHOT_OWNER"] = ownerName
        if provider != .auto { env["EARSHOT_LLM"] = provider.rawValue }
        // uv must never write a venv into the signed app bundle.
        env["UV_PROJECT_ENVIRONMENT"] = Self.venvDir.path
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONPYCACHEPREFIX"] = Self.venvDir.deletingLastPathComponent().appendingPathComponent("pycache").path
        for key in SecretKey.allCases {
            if let value = Keychain.app.read(key.rawValue) { env[key.envName] = value }
        }
        return env
    }
}

/// KEY=VALUE files such as ~/.config/secrets/openai.env (comments, `export ` and quotes allowed).
enum EnvFile {
    static func value(_ key: String, in text: String) -> String? {
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line.removeFirst(7) }
            guard let eq = line.firstIndex(of: "="), line[..<eq].trimmingCharacters(in: .whitespaces) == key else { continue }
            let value = line[line.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return value.isEmpty ? nil : value
        }
        return nil
    }
}

/// External tools the pipeline needs.
enum DependencyCheck {
    struct Missing: Hashable { let name: String; let install: String }

    static func missing() -> [Missing] {
        var out: [Missing] = []
        if find("uv") == nil { out.append(Missing(name: "uv", install: "brew install uv")) }
        if find("ffmpeg") == nil { out.append(Missing(name: "ffmpeg", install: "brew install ffmpeg")) }
        if !FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app") {
            out.append(Missing(name: "Google Chrome", install: "brew install --cask google-chrome"))
        }
        return out
    }

    static func find(_ tool: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "/usr/bin"]
            .map { "\($0)/\(tool)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
