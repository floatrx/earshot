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
                    Text(Duration.seconds(model.recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                        .monospacedDigit()
                    LevelWave(mic: model.recorder.micHistory, system: model.recorder.systemHistory)
                    Button { model.addMark() } label: {
                        HStack(spacing: 3) {
                            Image(systemName: model.recorder.marks.isEmpty ? "bookmark" : "bookmark.fill")
                            if !model.recorder.marks.isEmpty {
                                Text("\(model.recorder.marks.count)").monospacedDigit()
                                    .contentTransition(.numericText(value: Double(model.recorder.marks.count)))
                            }
                        }
                        .foregroundStyle(model.recorder.marks.isEmpty ? Color.secondary : Color.orange)
                        .animation(.snappy, value: model.recorder.marks.count)
                    }
                    .buttonStyle(.borderless)
                    .help("Позначити момент як важливий (⌃⌥B з будь-якої апки)")
                    PrepButton(model: model)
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
        // Hidden while recording, so «Зупинити» never lands in the overflow menu (⌘, and the menu-bar menu still work).
        if !model.recorder.isRecording {
            if #available(macOS 26.0, *) {
                // Its own item without a shared glass capsule: next to «Записати», not merged into it.
                ToolbarItem(placement: .primaryAction) { settingsButton }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { settingsButton }
            }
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

/// The last 30 s of both tracks: the mic above the centre line, the call audio below. A flat half means that
/// track is not being heard.
struct LevelWave: View {
    let mic: [Float]
    let system: [Float]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // No text legend: the toolbar has no room for it next to «Зупинити»; the tooltip names both halves.
        Group {
            Canvas { ctx, size in
                let n = RecordingSession.historyLength
                let barW = size.width / CGFloat(n)
                let mid = size.height / 2
                func draw(_ values: [Float], up: Bool, color: Color) {
                    let offset = n - values.count   // newest at the right edge
                    for (i, v) in values.enumerated() {
                        // sqrt: quiet speech stays visible next to loud peaks.
                        let h = max(0.5, CGFloat(sqrt(min(1, max(0, v)))) * (mid - 1))
                        let x = CGFloat(offset + i) * barW
                        let rect = CGRect(x: x, y: up ? mid - h : mid, width: max(barW, 0.6), height: h)
                        ctx.fill(Path(rect), with: .color(color))
                    }
                }
                draw(mic, up: true, color: SeriesColor.color(0, scheme))
                draw(system, up: false, color: SeriesColor.color(1, scheme))
                ctx.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(.secondary.opacity(0.4)))
            }
            .frame(width: 64, height: 22)
        }
        .help("Останні 30 с: мік (синій) угорі, звук дзвінка (помаранчевий) внизу. Порожня половина — ця доріжка нічого не чує.")
        .accessibilityLabel("Рівні звуку: мік і система")
    }
}

/// «Контекст» while recording: the prep card of the recorded project in a popover. Computed once per recording.
private struct PrepButton: View {
    let model: AppModel
    @State private var prep: CallPrep?
    @State private var shown = false

    var body: some View {
        // Always present (disabled without context): a toolbar item keeps the width it had when it first appeared.
        Button { shown.toggle() } label: { Image(systemName: "list.bullet.clipboard") }
            .buttonStyle(.borderless)
            .disabled(prep == nil)
            .help(prep.map { "Контекст з минулого дзвінка «\($0.lastTitle)»" } ?? "Контексту з минулих дзвінків нема")
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                if let prep { CallPrepView(prep: prep).environment(model).padding(14).frame(width: 380) }
            }
        .task(id: model.recorder.active?.dir) {
            guard let a = model.recorder.active else { prep = nil; return }
            prep = CallPrep.make(project: a.project, meetings: model.meetings, excluding: a.dir)
        }
    }
}
