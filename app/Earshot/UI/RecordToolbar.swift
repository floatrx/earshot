import SwiftUI

/// The window's toolbar: pick a project and record; while recording, the timer, levels and «Зупинити».
/// Two toolbar items, so the project picker and the red button do not merge into one capsule.
struct RecordToolbar: ToolbarContent {
    let model: AppModel
    @AppStorage("lastManualProject") private var project = ProjectStore.inbox

    var body: some ToolbarContent {
        if model.recorder.isRecording {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 10) {
                    Image(systemName: "record.circle.fill").foregroundStyle(.red)
                    Text(Duration.seconds(model.recorder.elapsed).formatted(.time(pattern: .hourMinuteSecond)))
                        .monospacedDigit()
                    VStack(spacing: 3) {
                        LevelMeter(title: "Мік", level: model.recorder.micLevel)
                        LevelMeter(title: "Система", level: model.recorder.systemLevel)
                    }
                    .frame(width: 150)
                }
                .padding(.horizontal, 8)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.stopRecording() } label: { Label("Зупинити", systemImage: "stop.fill") }
                    .labelStyle(.titleAndIcon)
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Picker("Проєкт", selection: $project) {
                    ForEach(projectNames, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu).fixedSize()
                .padding(.horizontal, 6)
                .help("Куди покласти запис")
            }
            ToolbarItem(placement: .primaryAction) {
                // A regular toolbar button (the same height as the project picker), red only in its icon.
                Button { model.startManualRecording(project: project) } label: {
                    Label {
                        Text("Записати").padding(.trailing, 6)   // the capsule hugs the text otherwise
                    } icon: {
                        Image(systemName: "record.circle.fill").foregroundStyle(.red)
                    }
                    .padding(.leading, 2)
                }
                .labelStyle(.titleAndIcon)
                .help("Записати мій мікрофон і звук системи")
            }
        }
        if #available(macOS 26.0, *) {
            // Its own item without a shared glass capsule: next to «Записати», not merged into it.
            ToolbarItem(placement: .primaryAction) { settingsButton }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .primaryAction) { settingsButton }
        }
    }

    private var settingsButton: some View {
        Button { model.showSettings?() } label: { Label("Налаштування", systemImage: "gearshape") }
            .help("Налаштування")
    }

    private var projectNames: [String] {
        let names = model.projects.projects.map(\.name)
        return names.contains(ProjectStore.inbox) ? names : names + [ProjectStore.inbox]
    }
}

/// Things that need attention, above the meeting list: interrupted calls, missing tools and keys, errors.
struct AttentionBanners: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let hasAny = !model.missingTools.isEmpty || !model.settings.savedKeys.contains(.openai)
            || model.recorder.lastError != nil || !model.interrupted.isEmpty || model.runner.lastFailure != nil
        if hasAny {
            VStack(alignment: .leading, spacing: 8) {
                if !model.missingTools.isEmpty { MissingToolsBanner(missing: model.missingTools) }
                if !model.settings.savedKeys.contains(.openai) {
                    Label("Додай OpenAI ключ у Налаштуваннях — без нього не буде транскрипції.", systemImage: "key")
                        .foregroundStyle(.orange)
                }
                if let error = model.recorder.lastError {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
                if let failure = model.runner.lastFailure {
                    Label("\(failure.message) — \(failure.dir.lastPathComponent)", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                InterruptedList()
            }
            .font(.caption)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 10).padding(.top, 8)
        }
    }
}
