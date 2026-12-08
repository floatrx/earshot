import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            GeneralTab().tabItem { Label("Загальне", systemImage: "gearshape") }
            PeopleTab().tabItem { Label("Люди", systemImage: "person.2") }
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
            LabeledContent("Розмір тексту") {
                HStack {
                    Text("A").font(.system(size: 11))
                    Slider(value: $settings.textScale, in: 0.8...1.6, step: 0.1)
                    Text("A").font(.system(size: 18))
                    Text("\(Int((settings.textScale * 100).rounded())) %").monospacedDigit()
                        .foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
            }
            Picker("Іконка в Доку", selection: $settings.dockIcon) {
                ForEach(DockIcon.allCases) { Text($0.title).tag($0) }
            }
            Picker("Розкладка вікна", selection: $settings.layout) {
                ForEach(WindowLayout.allCases) { Text($0.title).tag($0) }
            }
            Picker("Модель для чату «Запитати»", selection: $settings.chatProvider) {
                ForEach(ChatProvider.allCases) { Text($0 == .claude ? "Claude (claude -p)" : "Codex (codex exec)").tag($0) }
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
    @State private var usage = UsageSummary()

    private var llmLine: String {
        var parts: [String] = []
        if usage.llmTokens > 0 || usage.llmUSD > 0 { parts.append("\(usage.llmTokens / 1000)k токенів · \(Money.usd(usage.llmUSD))") }
        if usage.subscriptionCalls > 0 { parts.append("\(usage.subscriptionCalls) викл. на підписці Claude") }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    var body: some View {
        Form {
            KeyRow(key: .openai, title: "OpenAI API key",
                   hint: "Потрібен для транскрипції (обов'язково). Потрібні кредити на балансі, мінімум $5.",
                   help: URL(string: "https://platform.openai.com/api-keys")!)
            KeyRow(key: .anthropic, title: "Anthropic API key",
                   hint: "Потрібен, лише якщо вижимку робить Anthropic API.",
                   help: URL(string: "https://platform.claude.com/settings/keys")!)
            Text("Ключі зберігаються в Keychain і передаються пайплайну через змінні оточення.")
                .font(.caption).foregroundStyle(.secondary)
            Section("Витрати цього місяця (оцінка EarShot)") {
                LabeledContent("Розшифровка") {
                    Text("\(Int(usage.transcribeMinutes.rounded())) хв · \(Money.usd(usage.transcribeUSD))").monospacedDigit()
                }
                LabeledContent("Вижимки (LLM)") {
                    Text(llmLine).monospacedDigit()
                }
                LabeledContent("Разом") { Text(Money.usd(usage.totalUSD)).bold().monospacedDigit() }
                Link("Залишок кредитів і точні цифри — дашборд OpenAI ↗",
                     destination: URL(string: "https://platform.openai.com/usage")!)
                    .font(.caption)
                Text("Рахує лише виклики з цього Mac. Залишку кредитів OpenAI не віддає через API.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { usage = UsageSummary.month(root: model.settings.meetingsRoot) }
    }
}

private struct KeyRow: View {
    @Environment(AppModel.self) private var model
    let key: SecretKey
    let title: String
    let hint: String
    let help: URL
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
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(error ?? hint).font(.caption).foregroundStyle(error == nil ? Color.secondary : Color.red)
                Spacer(minLength: 0)
                Link("Де взяти ключ ↗", destination: help).font(.caption)
            }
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

/// «Люди»: the directory shared by every project — one face, a default role and aliases per person.
struct PeopleTab: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Teammate?
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Одне обличчя й роль за замовчуванням для людини в усіх проєктах. Роль у конкретному проєкті перекриває цю.")
                .font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(sorted) { person in
                    HStack(spacing: 12) {
                        FaceButton(face: Face(name: person.name, index: model.people.face(for: person.name))) { picked in
                            run { try model.people.setAvatar(picked, for: person.name) }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(person.name).font(.body.weight(.medium))
                                if isOwner(person) { Text("це ти").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(subtitle(person)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Змінити…") { editing = person }.buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("Змінити…") { editing = person }
                        if !isOwner(person) { Button("Це я") { model.settings.ownerName = person.name } }
                        if !isOwner(person) { Button("Видалити", role: .destructive) { run { try model.people.delete(person) } } }
                    }
                }
            }
            .frame(minHeight: 280)
            HStack {
                Button { adding = true } label: { Label("Додати людину", systemImage: "plus") }
                Spacer()
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }
        }
        .sheet(item: $editing) { p in
            TeammateSheet(person: p, isMe: isOwner(p)) { new, me in commit(new, replacing: p, me: me) }
        }
        .sheet(isPresented: $adding) {
            TeammateSheet(person: nil, isMe: false) { new, me in commit(new, replacing: nil, me: me) }
        }
        .onAppear { model.people.reload() }
    }

    /// The owner first, then by name.
    private var sorted: [Teammate] {
        model.people.people.sorted { (isOwner($0) ? 0 : 1, $0.name.lowercased()) < (isOwner($1) ? 0 : 1, $1.name.lowercased()) }
    }

    private func isOwner(_ p: Teammate) -> Bool { p.matches(model.settings.ownerName) }

    private func subtitle(_ p: Teammate) -> String {
        let parts = [p.role ?? "роль не вказана"] + (p.aliases.isEmpty ? [] : ["також: " + p.aliases.joined(separator: ", ")])
        return parts.joined(separator: " · ")
    }

    /// Saves a person; «Це я» makes them the owner (the name the transcript uses for my mic).
    private func commit(_ person: Teammate, replacing old: Teammate?, me: Bool) {
        run { try model.people.save(person, replacing: old) }
        if me { model.settings.ownerName = person.name }
    }

    private func run(_ action: () throws -> Void) {
        do { try action(); error = nil } catch { self.error = "Не вдалося зберегти people.json." }
    }
}

/// Add or edit one person: name, default role, aliases (other spellings of the same name).
private struct TeammateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let person: Teammate?
    let isMe: Bool
    let save: (Teammate, Bool) -> Void
    @State private var me = false
    @State private var name = ""
    @State private var role: String?
    @State private var aliases = ""

    var body: some View {
        Form {
            TextField("Ім'я", text: $name)
            Picker("Роль за замовчуванням", selection: $role) {
                Text("—").tag(String?.none)
                ForEach(Roles.all, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            TextField("Інші написання", text: $aliases, prompt: Text("через кому: Alex, Олександр"))
            Toggle("Це я", isOn: $me)
                .help("Мій мікрофон у транскрипті підписується цим ім'ям")
            HStack {
                Spacer()
                Button("Скасувати") { dismiss() }
                Button("Зберегти") {
                    var p = person ?? Teammate(name: "")
                    p.name = name.trimmingCharacters(in: .whitespaces)
                    p.role = role
                    p.aliases = aliases.split(separator: ",").compactMap { String($0).nonEmpty }
                    save(p, me)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.nonEmpty == nil)
            }
        }
        .padding(20).frame(width: 400)
        .onAppear {
            name = person?.name ?? ""
            role = person?.role
            aliases = person?.aliases.joined(separator: ", ") ?? ""
            me = isMe
        }
    }
}
