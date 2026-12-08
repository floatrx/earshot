import SwiftUI

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @State private var project: String?
    @State private var meeting: URL?
    @State private var meetings: [MeetingRef] = []
    @State private var newProject = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } content: {
            list
        } detail: {
            if let ref = meetings.first(where: { $0.url == meeting }) {
                MeetingDetailView(ref: ref)
            } else {
                ContentUnavailableView("Обери зустріч", systemImage: "text.bubble",
                                       description: Text("Тут з'являться вижимка, транскрипт і учасники."))
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .task(id: project) { await poll() }
        .onAppear {
            model.projects.reload()
            if project == nil { project = model.projects.projects.first?.name ?? ProjectStore.inbox }
        }
        .sheet(isPresented: $newProject) { NewProjectSheet { project = $0 } }
    }

    private var sidebar: some View {
        List(selection: $project) {
            Section("Проєкти") {
                ForEach(model.projects.projects.filter { !$0.isInbox }) { p in
                    Label(p.name, systemImage: "folder").badge(p.meetingCount).tag(p.name)
                }
            }
            Section {
                let inbox = model.projects.project(named: ProjectStore.inbox)
                Label(ProjectStore.inbox, systemImage: "tray").badge(inbox?.meetingCount ?? 0).tag(ProjectStore.inbox)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { newProject = true } label: { Label("Новий проєкт", systemImage: "plus") }
                .buttonStyle(.borderless).padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 210)
    }

    @ViewBuilder private var list: some View {
        if meetings.isEmpty {
            ContentUnavailableView {
                Label("Зустрічей ще нема", systemImage: "waveform")
            } description: {
                Text("Почни запис з меню earshot у меню-барі — або earshot сам запропонує запис, коли почнеться дзвінок.")
            }
        } else {
            List(meetings, selection: $meeting) { ref in
                MeetingRow(ref: ref).tag(ref.url)
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 320)
        }
    }

    /// Meetings of the selected project, refreshed every 2 s (status chips follow status.json).
    private func poll() async {
        while !Task.isCancelled {
            if let project {
                let fresh = model.meetings.meetings(in: project)
                if fresh != meetings { meetings = fresh }   // no re-render when nothing changed
                if meeting == nil || !meetings.contains(where: { $0.url == meeting }) { meeting = meetings.first?.url }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

struct MeetingRow: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ref.title).font(.body.weight(.medium)).lineLimit(1)
            if let subtitle = ref.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            let chip = ref.chip(recordingDir: model.recorder.active?.dir)
            if chip != .done { ChipView(chip: chip) }
        }
        .padding(.vertical, 3)
        .contextMenu {
            Button("Перейменувати…") { renaming = true }
        }
        .sheet(isPresented: $renaming) { RenameMeetingSheet(ref: ref) }
    }

    @State private var renaming = false
}

/// The user's title and note for a call. Blank title → the recognised topic shows again.
struct RenameMeetingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ref: MeetingRef
    @State private var title = ""
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Назва", text: $title, prompt: Text(ref.meeting?.topic ?? ref.title))
            TextField("Опис", text: $note, prompt: Text("Про що дзвінок, контекст для вижимки"), axis: .vertical)
                .lineLimit(3...8)
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Скасувати") { dismiss() }
                Button("Зберегти", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 440)
        .onAppear {
            title = ref.meeting?.title ?? ""
            note = ref.meeting?.description ?? ""
        }
    }

    private func save() {
        do {
            try model.meetings.rename(ref.url, title: title, description: note)
            dismiss()
        } catch {
            self.error = "Не вдалося зберегти meeting.json."
        }
    }
}

struct ChipView: View {
    let chip: MeetingChip

    var body: some View {
        Text(chip.title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch chip {
        case .recording, .failed: .red
        case .interrupted, .interruptedOrRecording, .unknownSpeakers: .orange
        case .queued, .processing: .blue
        case .done: .green
        }
    }
}

struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let created: (String) -> Void
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Назва проєкту", text: $name).onSubmit(create)
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Скасувати") { dismiss() }
                Button("Створити", action: create).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 360)
    }

    private func create() {
        do {
            let url = try model.projects.create(name: name)
            created(url.lastPathComponent)
            dismiss()
        } catch {
            self.error = "Не вдалося створити папку проєкту."
        }
    }
}
