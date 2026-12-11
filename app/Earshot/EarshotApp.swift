import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

@main
struct EarshotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The status item and the main window are AppKit (AppDelegate). A scene is still required.
        Settings {
            SettingsView().environment(AppModel.shared)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: StatusItemController?
    private var window: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A child that exits before reading its stdin must give a write error, not kill the app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        // `-appearance light|dark` (screenshots): force the look regardless of the system setting.
        switch UserDefaults.standard.string(forKey: "appearance") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        let model = AppModel.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { model.showDemoRecordPrompt() }
        let window = MainWindowController(model: model)
        self.window = window
        let settings = SettingsWindowController(model: model)
        model.showSettings = { settings.show() }
        statusItem = StatusItemController(model: model, window: window, settings: settings)
        if AppModel.launchFlags.openMain { window.show() }
    }

    /// ⌘Q (any quit) finishes a recording properly instead of leaving an «interrupted» call. A running
    /// pipeline keeps going on its own; its folder lock stops a second run on the next launch.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        if model.recorder.isRecording { model.stopRecording() }
        return .terminateNow
    }

    /// A click on the app in Finder or Spotlight while it runs shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.show()
        return false
    }
}

/// Shared app state.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()
    /// Opens the Settings window; set by the app delegate, used by the toolbar.
    var showSettings: (() -> Void)?
    let settings = AppSettings()
    let projects: ProjectStore
    let meetings: MeetingStore
    let people: PeopleStore
    let recorder = RecordingSession()
    let runner: PipelineRunner
    var missingTools = DependencyCheck.missing()
    private(set) var interrupted: [MeetingRef] = []
    private var callState = CallDetector.State()
    private let prompt = RecordPromptPanel()
    private var poller: Timer?

    /// Launch arguments: `-demo` (no auto-processing), `-openMain` (show the window at launch).
    /// `-meetingsRoot <path>` works through the UserDefaults argument domain.
    nonisolated static let launchFlags = (demo: CommandLine.arguments.contains("-demo"),
                                          openMain: CommandLine.arguments.contains("-openMain"))

    init() {
        projects = ProjectStore(root: settings.meetingsRoot)
        meetings = MeetingStore(root: settings.meetingsRoot)
        people = PeopleStore(root: settings.meetingsRoot)
        runner = PipelineRunner(settings: settings)
        Avatars.directory = settings.pipelineDir.appendingPathComponent("earshot/assets/avatars")
        refreshInterrupted()
        // A unit-test host or a demo launch must never process the user's meetings.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, !Self.launchFlags.demo {
            settings.importKeysFromSecretFiles()
            people.migrateIfNeeded(owner: settings.ownerName)
            runner.resumeUnfinished()
            startCallDetection()
        }
    }

    func startManualRecording(project: String) {
        Task { await recorder.start(project: project, appName: "Запис", bundleId: "", mode: .manual,
                                    target: .allExceptSelf, model: self) }
    }

    // MARK: call detection

    private func startCallDetection() {
        poller = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollCalls() }
        }
    }

    private func pollCalls() {
        let (next, events) = CallDetector.evaluate(snapshot: AudioProcesses.all(), state: callState, now: Date(),
                                                   ownPid: getpid())
        callState = next
        for event in events {
            switch event {
            case .callStarted(let base):
                if !recorder.isRecording { prompt.show(base: base, model: self) }
            case .callEnded(let base):
                if prompt.base == base { prompt.close() }
                if let active = recorder.active, active.bundleId == base {
                    stopRecording()
                    notify("Запис зупинено (дзвінок завершився)")
                }
            }
        }
    }

    func dismissCall(_ base: String) { callState.dismiss(base) }

    /// `-demo -showRecordPrompt <bundle id>` (screenshots, checks): the «Записати?» panel as if that app started a call.
    func showDemoRecordPrompt() {
        guard Self.launchFlags.demo, let base = UserDefaults.standard.string(forKey: "showRecordPrompt") else { return }
        prompt.show(base: base, model: self)
    }

    func startCallRecording(base: String, project: String) {
        let targets = AudioProcesses.matching(prefix: base).filter { $0.pid != getpid() }
        Task {
            await recorder.start(project: project, appName: CallDetector.appName(for: base), bundleId: base,
                                 mode: .call, target: targets.isEmpty ? .allExceptSelf : .processes(targets), model: self)
        }
    }

    private func notify(_ text: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "EarShot"
            content.body = text
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    func stopRecording() {
        if let dir = recorder.stop(model: self) {
            runner.enqueue(dir)
        }
        projects.reload()
        refreshInterrupted()
    }

    // MARK: export / import

    enum Transfer: Identifiable {
        case export(ExportScope)
        case `import`(URL)
        var id: String {
            switch self {
            case let .export(scope): "export:" + scope.id
            case let .import(url): "import:" + url.path
            }
        }
    }

    /// The export or import sheet the main window shows.
    var transfer: Transfer?

    /// Folder keys of the calls the pipeline or the recorder holds now: they are not exported.
    var busyFolderKeys: Set<String> {
        var urls = [recorder.active?.dir, runner.current].compactMap { $0 }
        urls += runner.queue.map(\.dir)
        urls += runner.pendingRetries
        return Set(urls.map(\.folderKey))
    }

    func pickImport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.message = "Обери архів EarShot (.zip)"
        if panel.runModal() == .OK, let url = panel.url { transfer = .import(url) }
    }

    /// The project the last import filled; the main window switches to it.
    var importedProject: String?

    /// After an import: projects, people and lists reload from disk.
    func didImport() {
        projects.reload()
        people.reload()
        notesRevision += 1
    }

    /// Archive, restore or delete a call; refused while it is recorded, processed or queued.
    @discardableResult
    func archiveMeeting(_ url: URL) -> Bool { change(url) { _ = try meetings.archive(url) } }
    @discardableResult
    func restoreMeeting(_ url: URL) -> Bool { change(url) { _ = try meetings.restore(url) } }
    @discardableResult
    func deleteMeeting(_ url: URL) -> Bool { change(url) { try meetings.deletePermanently(url) } }

    private func change(_ url: URL, _ action: () throws -> Void) -> Bool {
        moveError = nil
        if url.isSameFolder(recorder.active?.dir) || url.isSameFolder(runner.current) {
            moveError = "Запис ще пишеться або обробляється — спробуй, коли обробка завершиться."
            return false
        }
        do {
            try action()
            runner.forget(url)   // a queued job or a pending retry must not recreate the old folder
            projects.reload()
            refreshInterrupted()
            return true
        } catch {
            moveError = "Не вдалося: \(error.localizedDescription)"
            return false
        }
    }

    /// Moves a call to another project. Returns the new folder, or nil (with `moveError` set) when the
    /// call is being recorded, processed or waits in the queue: the pipeline holds its path.
    @discardableResult
    func moveMeeting(_ url: URL, to project: String) -> URL? {
        moveError = nil
        let busy = url.isSameFolder(recorder.active?.dir) || url.isSameFolder(runner.current)
        if busy {
            moveError = "Запис ще пишеться або обробляється — перемісти його, коли обробка завершиться."
            return nil
        }
        do {
            let dest = try meetings.move(url, toProject: project)
            // Its queued job or pending retry follows the call to its new folder.
            let wasWaiting = runner.queue.contains { $0.dir.isSameFolder(url) }
            || runner.pendingRetries.contains { $0.isSameFolder(url) }
            runner.forget(url)
            if wasWaiting { runner.enqueue(dest) }
            projects.reload()
            refreshInterrupted()
            return dest
        } catch {
            moveError = "Не вдалося перемістити: \(error.localizedDescription)"
            return nil
        }
    }

    var moveError: String?

    /// Renames a project; refused while one of its calls is recorded, processed or waits in the queue.
    /// Returns the new name, or nil with `moveError` set.
    @discardableResult
    func renameProject(_ old: String, to newName: String) -> String? {
        moveError = nil
        let dir = projects.root.appendingPathComponent(old).standardizedFileURL.path + "/"
        let inProject = { (url: URL?) in url.map { $0.standardizedFileURL.path.hasPrefix(dir) } ?? false }
        if inProject(recorder.active?.dir) || inProject(runner.current) || runner.queue.contains(where: { inProject($0.dir) })
            || runner.pendingRetries.contains(where: { inProject($0) }) {
            moveError = "У проєкті «\(old)» зараз пишеться або обробляється дзвінок — перейменуй, коли обробка завершиться."
            return nil
        }
        do {
            let new = try projects.rename(old, to: newName)
            let defaults = UserDefaults.standard
            if defaults.string(forKey: "lastManualProject") == old { defaults.set(new, forKey: "lastManualProject") }
            refreshInterrupted()
            return new
        } catch {
            moveError = "Не вдалося перейменувати: \(error.localizedDescription)"
            return nil
        }
    }

    /// Bookmarks the current moment of the recording; a no-op when nothing is recorded.
    func addMark() {
        guard recorder.isRecording else { return }
        let before = recorder.marks.count
        recorder.addMark(model: self)
        if recorder.marks.count > before {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            NSSound(named: "Tink")?.play()
        }
    }

    /// Bumped on every status or note change, so lists and the board reload at once instead of on the next poll.
    var notesRevision = 0

    /// Moves a call to another board column; the change is logged in its notes feed.
    @discardableResult
    func setStatus(_ status: CallStatus, for url: URL) -> Bool {
        do {
            try NotesStore.setStatus(status, for: url)
            notesRevision += 1
            return true
        } catch {
            moveError = "Не вдалося зберегти статус: \(error.localizedDescription)"
            return false
        }
    }

    func refreshInterrupted() {
        interrupted = projects.projects.flatMap { meetings.meetings(in: $0.name) }.filter(\.isInterrupted)
    }

    /// «Обробити те, що є»: close the interrupted meeting at its last write and process it.
    func processInterrupted(_ ref: MeetingRef) {
        let caf = ref.url.appendingPathComponent("system.caf")
        let lastWrite = (try? caf.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        try? meetings.update(ref.url) { $0.endedAt = ISODate.string(lastWrite) }
        refreshInterrupted()
        runner.enqueue(ref.url)
    }

    func rootChanged() {
        projects.root = settings.meetingsRoot
        meetings.root = settings.meetingsRoot
        people.root = settings.meetingsRoot
    }
}
