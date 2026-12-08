import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("Загальне", systemImage: "gearshape") }
            KeysTab().tabItem { Label("Ключі", systemImage: "key") }
        }
        .frame(width: 520)
        .padding(20)
    }
}

private struct GeneralTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            LaunchAtLoginToggle()
            TextField("Моє ім'я в транскрипті", text: $settings.ownerName)
            LabeledContent("Папка зустрічей") {
                HStack {
                    Text(settings.meetingsRoot.path).lineLimit(1).truncationMode(.middle)
                    Button("Змінити…") { pick(\.meetingsRoot) }
                }
            }
            LabeledContent("Папка пайплайну") {
                HStack {
                    Text(settings.pipelineDir.path).lineLimit(1).truncationMode(.middle)
                    Button("Змінити…") { pick(\.pipelineDir) }
                }
            }
            Picker("Модель для вижимки", selection: $settings.provider) {
                ForEach(LLMProvider.allCases) { Text($0.title).tag($0) }
            }
            Text("Автоматично: Claude CLI, якщо встановлено; інакше Anthropic API з ключем; інакше OpenAI.")
                .font(.caption).foregroundStyle(.secondary)
            if !model.missingTools.isEmpty {
                MissingToolsBanner(missing: model.missingTools)
            }
        }
        .formStyle(.grouped)
    }

    private func pick(_ key: ReferenceWritableKeyPath<AppSettings, URL>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.settings[keyPath: key]
        if panel.runModal() == .OK, let url = panel.url {
            model.settings[keyPath: key] = url
            if key == \AppSettings.meetingsRoot { model.rootChanged() }
        }
    }
}

private struct KeysTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            KeyRow(key: .openai, title: "OpenAI API key", hint: "Потрібен для транскрипції (обов'язково).")
            KeyRow(key: .anthropic, title: "Anthropic API key",
                   hint: "Потрібен, лише якщо вижимку робить Anthropic API.")
            Text("Ключі зберігаються в Keychain і передаються пайплайну через змінні оточення.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

private struct KeyRow: View {
    @Environment(AppModel.self) private var model
    let key: SecretKey
    let title: String
    let hint: String
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField(title, text: $draft, prompt: Text(saved ? "збережено ✓" : "sk-…"))
                    .onSubmit(save)
                Button("Зберегти", action: save).disabled(draft.isEmpty)
                if saved { Button("Видалити", role: .destructive) { model.settings.deleteKey(key) } }
            }
            Text(error ?? hint).font(.caption).foregroundStyle(error == nil ? Color.secondary : Color.red)
        }
    }

    private var saved: Bool { model.settings.savedKeys.contains(key) }

    private func save() {
        do {
            try model.settings.saveKey(key, draft)
            draft = ""
            error = nil
        } catch {
            self.error = "Не вдалося зберегти в Keychain."
        }
    }
}

/// «Запускати при вході» through SMAppService; the login item is named after the app, `earshot`.
private struct LaunchAtLoginToggle: View {
    @State private var enabled = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Запускати при вході в систему", isOn: Binding(get: { enabled }, set: set))
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = "Не вдалося змінити автозапуск: \(error.localizedDescription)"
        }
        enabled = SMAppService.mainApp.status == .enabled
    }
}
