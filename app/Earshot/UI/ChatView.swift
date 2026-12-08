import SwiftUI

/// «Запитати»: questions about this call or the whole project, answered by `claude -p` or `codex exec`.
struct ChatView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @AppStorage("chatScope") private var scope = ChatScope.call
    @State private var session: ChatSession?
    @State private var question = ""
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var settings = model.settings
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("", selection: $scope) {
                    Text("Цей дзвінок").tag(ChatScope.call)
                    Text("Увесь проєкт «\(ref.meeting?.project ?? "")»").tag(ChatScope.project)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Picker("Модель", selection: $settings.chatProvider) {
                    ForEach(ChatProvider.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if let session, !session.turns.isEmpty {
                    Button("Очистити") { session.clear() }.disabled(session.running)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            if let session { messages(session) }
            Divider()
            inputBar
        }
        .task(id: "\(ref.url.path)|\(scope.rawValue)") { session = ChatSession(scope: scope, meeting: ref.url) }
    }

    private func messages(_ s: ChatSession) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if s.turns.isEmpty && s.pending == nil { starters(s) }
                    ForEach(s.turns) { bubble($0.role == "user", $0.text, provider: $0.provider) }
                    if let q = s.pending {
                        bubble(true, q, provider: nil)
                        bubble(false, s.streaming.isEmpty ? "Думаю…" : s.streaming, provider: model.settings.chatProvider.rawValue)
                            .opacity(s.streaming.isEmpty ? 0.6 : 1)
                    }
                    if let e = s.error {
                        Label(e, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
            }
            .onChange(of: s.streaming) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: s.turns.count) { proxy.scrollTo("end", anchor: .bottom) }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func bubble(_ mine: Bool, _ text: String, provider: String?) -> some View {
        let md = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        return HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: .leading, spacing: 4) {
                Text(md).font(.system(size: 13 * model.settings.textScale)).textSelection(.enabled)
                if !mine, let provider { Text(provider == "codex" ? "Codex" : "Claude").font(.caption2).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(mine ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 12))
            if !mine { Spacer(minLength: 60) }
        }
    }

    private func starters(_ s: ChatSession) -> some View {
        let chips = presets
        return VStack(alignment: .leading, spacing: 8) {
            Text(scope == .call ? "Запитай про цей дзвінок" : "Запитай про всі дзвінки проєкту")
                .font(.headline)
            Text("Відповідає \(model.settings.chatProvider.title) на твоїй підписці. Текст дзвінків іде в модель.")
                .font(.caption).foregroundStyle(.secondary)
            FlowChips(items: chips) { ask($0) }
        }
        .padding(.vertical, 8)
    }

    /// Starter questions; an even count, so the two-column grid has no hole.
    private var presets: [String] {
        let owner = model.settings.ownerName
        return scope == .call ? [
            "Які задачі на \(owner)?",
            "Що вирішили?",
            "Хто що пообіцяв і до коли?",
            "Які питання лишились відкритими?",
            "Які ризики й блокери згадували?",
            "Які цифри, дати й терміни прозвучали?",
            "Позиція кожного учасника — коротко",
            "Конспект на 5 пунктів",
            "Напиши фоллоу-ап повідомлення команді",
            "Порядок денний наступного дзвінка",
        ] : [
            "Що зависло і чекає рішення?",
            "Які задачі досі відкриті?",
            "Хронологія рішень по проєкту",
            "Хто за що відповідає?",
            "Про що говорили останнім часом?",
            "Що змінилось у планах з часом?",
            "Які ризики й проблеми повторюються?",
            "Які питання ставили найчастіше?",
            "Статус-апдейт для клієнта",
            "Порядок денний наступного синку",
        ]
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            // The presets stay one click away after the first question.
            Menu {
                ForEach(presets, id: \.self) { q in Button(q) { ask(q) } }
            } label: {
                Label("Ідеї", systemImage: "sparkles")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .disabled(session?.running == true)
            .help("Готові питання")
            TextField("Запитай…", text: $question, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...5).focused($focused)
                .onSubmit { ask(question) }
            if session?.running == true {
                Button { session?.stop() } label: { Label("Зупинити", systemImage: "stop.fill") }
            } else {
                Button { ask(question) } label: { Label("Надіслати", systemImage: "arrow.up.circle.fill") }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .onAppear { focused = true }
    }

    private func ask(_ q: String) {
        guard let session, !session.running else { return }
        session.send(q, provider: model.settings.chatProvider, settings: model.settings)
        question = ""
    }
}

/// Starter questions as wrapping capsules.
struct FlowChips: View {
    let items: [String]
    let tap: (String) -> Void

    var body: some View {
        // Two columns fill the width evenly whatever the count.
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { tap(item) } label: {
                    Text(item).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
