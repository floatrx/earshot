import SwiftUI

struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        icon.onAppear {
            // `-openMain`: show the window at launch (screenshots, demo videos). The label renders at launch.
            if AppModel.launchFlags.openMain {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        if model.recorder.isRecording {
            HStack(spacing: 4) {
                Image(systemName: "record.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.red)
                // The status item drops font modifiers from a Text label, so its proportional digits made
                // the item jitter every second. A rendered template image keeps tabular digits and still
                // follows the menu bar's light/dark tint.
                Image(nsImage: MenuBarTimer.image(Duration.seconds(model.recorder.elapsed)
                    .formatted(.time(pattern: .minuteSecond))))
            }
        } else if model.runner.current != nil {
            Image(systemName: MenuBarSymbols.processing)
        } else {
            Image(systemName: "waveform")
        }
    }
}

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @AppStorage("lastManualProject") private var project = ProjectStore.inbox

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !model.missingTools.isEmpty { MissingToolsBanner(missing: model.missingTools) }
            if !model.settings.savedKeys.contains(.openai) {
                Label("Додай OpenAI ключ у Налаштуваннях — без нього не буде транскрипції.", systemImage: "key")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let error = model.recorder.lastError {
                Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
            }
            Divider()
            if model.recorder.isRecording { recordingControls } else { idleControls }
            PipelineStatusView()
            InterruptedList()
            Divider()
            Button("Відкрити earshot") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Налаштування…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",")
            Button("Вийти") {
                if model.recorder.isRecording { model.stopRecording() }
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(width: 300)
        .onAppear {
            model.projects.reload()
            model.refreshInterrupted()
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "waveform").foregroundStyle(.secondary)
            Text("earshot").font(.headline)
            Spacer()
            Text(model.recorder.isRecording ? "Запис" : "Не записує")
                .font(.caption).foregroundStyle(model.recorder.isRecording ? .red : .secondary)
        }
    }

    private var idleControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Проєкт", selection: $project) {
                ForEach(projectNames, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)
            Button {
                model.startManualRecording(project: project)
            } label: {
                Label("Почати запис (вся система)", systemImage: "record.circle")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }

    private var recordingControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "record.circle.fill").foregroundStyle(.red)
                Text(Duration.seconds(model.recorder.elapsed).formatted(.time(pattern: .hourMinuteSecond)))
                    .font(.system(.title3, design: .monospaced))
                Spacer()
                Text(model.recorder.active?.project ?? "").font(.caption).foregroundStyle(.secondary)
            }
            LevelMeter(title: "Мік", level: model.recorder.micLevel)
            LevelMeter(title: "Система", level: model.recorder.systemLevel)
            Button {
                model.stopRecording()
            } label: {
                Label("Зупинити", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var projectNames: [String] {
        let names = model.projects.projects.map(\.name)
        return names.contains(ProjectStore.inbox) ? names : names + [ProjectStore.inbox]
    }
}

struct LevelMeter: View {
    let title: String
    let level: Float

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).frame(width: 56, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(level > 0.9 ? Color.red : Color.green)
                        .frame(width: geo.size.width * CGFloat(min(1, sqrt(level))))
                }
            }
            .frame(height: 6)
        }
    }
}

struct PipelineStatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let dir = model.runner.current {
            Label("Обробка: \(model.runner.currentStep ?? "старт") — \(dir.lastPathComponent)",
                  systemImage: "gearshape.2").font(.caption)
            if !model.runner.queue.isEmpty {
                Text("У черзі: \(model.runner.queue.count)").font(.caption).foregroundStyle(.secondary)
            }
        }
        if let failure = model.runner.lastFailure {
            Label("\(failure.message) — \(failure.dir.lastPathComponent)", systemImage: "exclamationmark.circle")
                .font(.caption).foregroundStyle(.orange)
        }
    }
}

struct InterruptedList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.interrupted) { ref in
            VStack(alignment: .leading, spacing: 4) {
                Label("Запис перервано: \(ref.title)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                Button("Обробити те, що є") { model.processInterrupted(ref) }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(model.recorder.active?.dir == ref.url)
            }
        }
    }
}

struct MissingToolsBanner: View {
    let missing: [DependencyCheck.Missing]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Не вистачає: \(missing.map(\.name).joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            ForEach(missing, id: \.self) { m in
                Text(m.install).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .font(.caption)
    }
}

/// Renders the menu-bar timer as a template image with tabular digits; cached per string.
@MainActor
enum MenuBarTimer {
    private static var cache: (String, NSImage)?

    static func image(_ text: String) -> NSImage {
        if let cache, cache.0 == text { return cache.1 }
        let renderer = ImageRenderer(content: Text(text)
            .font(.system(size: 13, weight: .regular).monospacedDigit())
            .foregroundStyle(.black))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        cache = (text, image)
        return image
    }
}

/// Menu-bar symbols, in one place so a test can check they exist (a missing name renders as a blank item).
enum MenuBarSymbols {
    static let idle = "waveform"
    static let processing = "waveform.badge.magnifyingglass"
    static let recording = "record.circle.fill"
}
