import SwiftUI

/// «З минулого дзвінка»: open tasks, open questions, my last note and the board, plus «✨ Коротко від AI».
/// Used in the «Записати?» panel, in the recording toolbar's «Контекст» popover and in «Підготуватися…».
struct CallPrepView: View {
    @Environment(AppModel.self) private var model
    let prep: CallPrep
    var maxTasks = 5
    @State private var session: ChatSession?
    @State private var asked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text("З минулого дзвінка").fontWeight(.semibold)
                Text("· «\(prep.lastTitle)» · \(prep.age())").lineLimit(1).truncationMode(.middle)
            }
            .font(.caption).foregroundStyle(.secondary)

            ForEach(prep.openTasks.prefix(maxTasks)) { task in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "square").font(.caption).foregroundStyle(.secondary)
                    Text(task.title).lineLimit(2)
                    Spacer(minLength: 4)
                    if task.unassigned {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help("Ніхто не взяв")
                    } else if let owner = task.owner {
                        Text(owner).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if prep.openTasks.count > maxTasks {
                Text("ще \(prep.openTasks.count - maxTasks)").font(.caption).foregroundStyle(.secondary)
            }
            if prep.openTasks.isEmpty, !prep.lastCall.tasks.isEmpty {
                Label("Усі задачі з минулого дзвінка закриті", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(BoardColors.color(.done))
            }
            ForEach(prep.questions.prefix(2), id: \.self) { q in
                Label { Text(q).lineLimit(2) } icon: { Image(systemName: "questionmark.circle").foregroundStyle(.blue) }
            }
            if let note = prep.latestNote {
                Label { Text(note).lineLimit(2) } icon: { Image(systemName: "note.text").foregroundStyle(.secondary) }
            }
            if prep.todo + prep.doing > 0 {
                Label("Дошка: \(prep.todo) TODO · \(prep.doing) IN PROGRESS", systemImage: "rectangle.split.3x1")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ai
        }
        .font(.callout)
        .task(id: prep.lastCall.url) { session = ChatSession(scope: .project, meeting: prep.lastCall.url) }
    }

    /// The project chat answers a fixed question; the answer stays in «Запитати» → «Увесь проєкт».
    @ViewBuilder private var ai: some View {
        if asked, let session {
            let text = session.running ? session.streaming
                : (session.turns.last(where: { $0.role == "assistant" })?.text ?? "")
            ScrollView {
                Text(text.isEmpty ? "Думаю…" : ((try? AttributedString(markdown: text, options:
                        .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)))
                    .font(.callout).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 200)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            if let e = session.error { Text(e).font(.caption).foregroundStyle(.red) }
        }
        HStack {
            if session?.running == true {
                Button { session?.stop() } label: { Label("Зупинити", systemImage: "stop.fill") }
            } else {
                Button {
                    asked = true
                    session?.send(CallPrep.aiQuestion, provider: model.settings.chatProvider, settings: model.settings)
                } label: { Label(asked ? "Ще раз від AI" : "Коротко від AI", systemImage: "sparkles") }
                    .help("Підготовка з останніх дзвінків проєкту (claude -p, ~10–20 с); відповідь лишиться в «Запитати»")
            }
        }
        .controlSize(.small)
    }
}
