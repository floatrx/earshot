import SwiftUI

/// «Замітки»: the call's status and the owner's comment feed, with status changes as grey lines.
struct NotesView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @State private var notes = NotesFile()
    @State private var draft = ""
    @State private var editing: String?
    @State private var editText = ""
    @State private var error: String?
    @FocusState private var focus: Field?
    @AppStorage("tasksExpanded") private var tasksExpanded = true

    private enum Field: Hashable { case input, edit(String) }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            if !ref.tasks.isEmpty {
                Divider()
                checklist
            }
            Divider()
            feed
            Divider()
            input
        }
        .task(id: TaskKey(url: ref.url, revision: model.notesRevision)) { notes = NotesStore.load(ref.url) ?? NotesFile() }
    }

    private struct TaskKey: Hashable { let url: URL; let revision: Int }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Text("Статус").font(.callout).foregroundStyle(.secondary)
            Picker("Статус", selection: Binding(get: { notes.status }, set: { model.setStatus($0, for: ref.url) })) {
                ForEach(CallStatus.allCases) { s in Label(s.title, systemImage: s.symbol).tag(s) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer()
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if notes.entries.isEmpty {
                        ContentUnavailableView("Заміток ще нема", systemImage: "note.text",
                                               description: Text("Пиши, що зроблено, що чекає і кого смикнути. Зміни статусу теж з'являються тут."))
                            .padding(.top, 40)
                    }
                    ForEach(notes.entries) { e in
                        if e.isStatusChange { statusLine(e) } else if e.isTaskChange { taskLine(e) } else { comment(e) }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
                .animation(.snappy, value: notes.entries)
            }
            .onChange(of: notes.entries.count) { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .bottom) } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    private func statusLine(_ e: NoteEntry) -> some View {
        HStack(spacing: 6) {
            Image(systemName: e.to?.symbol ?? "circle").foregroundStyle(BoardColors.color(e.to ?? .todo))
            Text("\(e.from?.title ?? "TODO") → \(e.to?.title ?? "")")
            Text("·")
            Text(NotesFormat.when(e.date))
        }
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 2)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private func taskLine(_ e: NoteEntry) -> some View {
        HStack(spacing: 6) {
            Image(systemName: e.done == true ? "checkmark.square.fill" : "arrow.uturn.backward.square")
                .foregroundStyle(e.done == true ? BoardColors.color(.done) : .secondary)
            Text(e.done == true ? "Зроблено: \(e.task ?? "")" : "Знову відкрито: \(e.task ?? "")").lineLimit(1)
            Text("·")
            Text(NotesFormat.when(e.date))
        }
        .font(.caption).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 2)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// «Задачі з вижимки»: the summary's tasks as checkboxes; when all are done, an offer to move the call to DONE.
    private var checklist: some View {
        let done = ref.tasks.filter { notes.isDone($0) }.count
        return VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(.snappy) { tasksExpanded.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(tasksExpanded ? 90 : 0))
                    Text("Задачі з вижимки").font(.callout.weight(.semibold))
                    Text("\(done)/\(ref.tasks.count)").font(.callout).monospacedDigit()
                        .foregroundStyle(done == ref.tasks.count ? BoardColors.color(.done) : .secondary)
                        .contentTransition(.numericText(value: Double(done)))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if tasksExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(ref.tasks) { task in taskRow(task) }
                    }
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
            if done == ref.tasks.count, notes.status != .done {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(BoardColors.color(.done))
                    Text("Усі задачі закриті").font(.callout)
                    Spacer()
                    Button("Перенести в DONE") { model.setStatus(.done, for: ref.url) }.controlSize(.small)
                }
                .padding(8)
                .background(BoardColors.color(.done).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .animation(.snappy, value: done)
    }

    private func taskRow(_ task: SummaryTask) -> some View {
        let isDone = notes.isDone(task)
        return Toggle(isOn: Binding(get: { isDone }, set: { v in perform { try NotesStore.setTask(task, done: v, in: ref.url) } })) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(task.title).strikethrough(isDone).foregroundStyle(isDone ? .secondary : .primary)
                if task.unassigned {
                    Label("ніхто не взяв", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon)
                        .font(.caption).foregroundStyle(.orange)
                } else if let owner = task.owner {
                    Text(owner).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.checkbox)
    }

    private func comment(_ e: NoteEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(NotesFormat.when(e.date)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if editing != e.id {
                    Menu {
                        Button("Редагувати") { startEdit(e) }
                        Button("Видалити", role: .destructive) { perform { try NotesStore.delete(e.id, in: ref.url) } }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            if editing == e.id {
                TextField("Замітка", text: $editText, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...10)
                    .focused($focus, equals: .edit(e.id))
                    .onSubmit { saveEdit(e.id) }
                    .onExitCommand { editing = nil; focus = .input }
                HStack {
                    Spacer()
                    Button("Скасувати") { editing = nil; focus = .input }
                    Button("Зберегти") { saveEdit(e.id) }.keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            } else {
                Text(Self.markdown(e.text ?? "")).font(.system(size: 13 * model.settings.textScale))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .contextMenu {
            Button("Редагувати") { startEdit(e) }
            Button("Скопіювати") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(e.text ?? "", forType: .string)
            }
            Button("Видалити", role: .destructive) { perform { try NotesStore.delete(e.id, in: ref.url) } }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Нова замітка…  (⌥⏎ — новий рядок)", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...6).focused($focus, equals: .input)
                .onSubmit(add)
            Button(action: add) { Label("Додати", systemImage: "arrow.up.circle.fill") }
                .disabled(draft.nonEmpty == nil)
        }
        .padding(12)
    }

    /// Literal text with inline Markdown; never a localization key, so «50%» or «%@» stay as typed.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }

    private func add() {
        let text = draft
        perform { try NotesStore.add(text, to: ref.url) }
        if error == nil { draft = "" }
        focus = .input
    }

    private func startEdit(_ e: NoteEntry) {
        editText = e.text ?? ""
        editing = e.id
        // The field appears in this update; focus it on the next one.
        Task { @MainActor in focus = .edit(e.id) }
    }

    private func saveEdit(_ id: String) {
        let text = editText
        perform { try NotesStore.update(id, text: text, in: ref.url) }
        editing = nil
        focus = .input
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            error = nil
            model.notesRevision += 1
        } catch {
            self.error = "Не вдалося зберегти notes.json"
        }
    }
}

enum NotesFormat {
    /// «09.12 10:14», or «09.12.2025 10:14» for another year.
    static func when(_ date: Date?) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        f.dateFormat = sameYear ? "dd.MM HH:mm" : "dd.MM.yyyy HH:mm"
        return f.string(from: date)
    }
}

/// Column colours, from the validated categorical palette (blue, amber, green).
enum BoardColors {
    static func color(_ s: CallStatus) -> Color {
        switch s {
        case .todo: Color(light: 0x257DE0, dark: 0x338CED)
        case .doing: Color(light: 0xF2A600, dark: 0xD28E05)
        case .done: Color(light: 0x00B894, dark: 0x00A888)
        }
    }
}

extension Color {
    /// A colour that follows the window's appearance.
    init(light: UInt32, dark: UInt32) {
        func ns(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }
}
