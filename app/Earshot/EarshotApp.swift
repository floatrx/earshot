import SwiftUI

@main
struct EarshotApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            MenuBarLabel().environment(model)
        }
        .menuBarExtraStyle(.window)

        mainWindow

        Settings {
            SettingsView()
                .environment(model)
        }
    }

    private var mainWindow: some Scene {
        Window("earshot", id: "main") { MainWindow().environment(model) }
    }
}

/// Shared app state.
@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let projects: ProjectStore
    let meetings: MeetingStore
    let recorder = RecordingSession()
    let runner: PipelineRunner
    var missingTools = DependencyCheck.missing()
    private(set) var interrupted: [MeetingRef] = []

    /// Launch arguments: `-demo` (no auto-processing), `-openMain` (show the window at launch).
    /// `-meetingsRoot <path>` works through the UserDefaults argument domain.
    nonisolated static let launchFlags = (demo: CommandLine.arguments.contains("-demo"),
                                          openMain: CommandLine.arguments.contains("-openMain"))

    init() {
        projects = ProjectStore(root: settings.meetingsRoot)
        meetings = MeetingStore(root: settings.meetingsRoot)
        runner = PipelineRunner(settings: settings)
        refreshInterrupted()
        // A unit-test host or a demo launch must never process the user's meetings.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil, !Self.launchFlags.demo {
            runner.resumeUnfinished()
        }
    }

    func startManualRecording(project: String) {
        Task { await recorder.start(project: project, appName: "Запис", bundleId: "", mode: .manual,
                                    target: .allExceptSelf, model: self) }
    }

    func stopRecording() {
        if let dir = recorder.stop(model: self) {
            runner.enqueue(dir)
        }
        projects.reload()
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
    }
}
