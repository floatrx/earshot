import SwiftUI

@main
struct EarshotApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(systemName: "waveform")
        }
        .menuBarExtraStyle(.window)

        Window("earshot", id: "main") {
            Text("Головне вікно з'явиться в наступній версії.")
                .padding(40)
                .environment(model)
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

/// Shared app state.
@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let projects: ProjectStore
    let meetings: MeetingStore
    var missingTools = DependencyCheck.missing()

    init() {
        projects = ProjectStore(root: settings.meetingsRoot)
        meetings = MeetingStore(root: settings.meetingsRoot)
    }

    func rootChanged() {
        projects.root = settings.meetingsRoot
        meetings.root = settings.meetingsRoot
    }
}
