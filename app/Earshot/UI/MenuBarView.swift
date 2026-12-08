import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform").foregroundStyle(.secondary)
                Text("earshot").font(.headline)
                Spacer()
                Text("Не записує").font(.caption).foregroundStyle(.secondary)
            }
            if !model.missingTools.isEmpty { MissingToolsBanner(missing: model.missingTools) }
            if !model.settings.savedKeys.contains(.openai) {
                Label("Додай OpenAI ключ у Налаштуваннях — без нього не буде транскрипції.",
                      systemImage: "key").font(.caption).foregroundStyle(.orange)
            }
            Divider()
            Button("Почати запис (вся система)") {}
                .disabled(true)
                .help("З'явиться в Task 8")
            Button("Відкрити earshot") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Налаштування…") {
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",")
            Divider()
            Button("Вийти") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        .buttonStyle(.plain)
        .padding(14)
        .frame(width: 280)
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
