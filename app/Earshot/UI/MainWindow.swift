import SwiftUI

/// The list row that opens «Огляд проєкту» instead of a call.
let overviewTag = URL(string: "earshot:overview")!

struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @State private var project: String?
    @State private var meeting: URL?
    @State private var meetings: [MeetingRef] = []
    @State private var newProject = false
    @State private var styling: String?
    @State private var renamingProject: String?
    @State private var preparing: String?
    @AppStorage("mainView") private var mainView = MainViewMode.list
    /// The call opened from the board: only its header offers «← Дошка». Window state, never persisted.
    @State private var openedFromBoard: URL?
    @State private var columns = NavigationSplitViewVisibility.all

    /// The board replaces the list and the detail; the archive has no board.
    private var boardMode: Bool { mainView == .board && project != ProjectStore.archive }

    var body: some View {
        Group {
            if model.settings.layout == .classic && boardMode {
                // A three-column split ignores `.detailOnly`: the board gets its own two-column split, projects kept.
                NavigationSplitView {
                    sidebar
                } detail: {
                    detail
                }
            } else if model.settings.layout == .classic {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar
                } content: {
                    list.safeAreaInset(edge: .top, spacing: 0) { ViewModePicker(mainView: $mainView).padding(10) }
                } detail: {
                    detail
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    list.safeAreaInset(edge: .top, spacing: 10) {
                        ProjectSwitcher(project: $project, newProject: $newProject, styling: $styling, renaming: $renamingProject, preparing: $preparing,
                                    mainView: $mainView)
                    }
                } detail: {
                    detail
                }
            }
        }
        .onChange(of: boardMode, initial: true) {
            withAnimation(.snappy) { columns = boardMode ? .detailOnly : .all }
            if boardMode { openedFromBoard = nil }
        }
        .sheet(item: $styling) { name in ProjectLookSheet(project: name) }
        .sheet(item: $preparing) { name in PrepSheet(project: name) }
        .sheet(item: $renamingProject) { name in
            RenameProjectSheet(project: name) { new in if project == name { project = new } }
        }
        .alert("Не вдалося", isPresented: Binding(get: { model.moveError != nil },
                                                        set: { if !$0 { model.moveError = nil } })) {
            Button("OK") { model.moveError = nil }
        } message: { Text(model.moveError ?? "") }
        .frame(minWidth: 960, minHeight: 600)   // narrower, «Записати» falls into the toolbar overflow
        .task(id: PollKey(project: project, revision: model.notesRevision)) { [project] in await poll(project) }
        .onAppear {
            model.projects.reload()
            if project == nil { project = model.projects.projects.first?.name ?? ProjectStore.inbox }
            // `-openOverview YES` (screenshots): start on «Огляд проєкту».
            if UserDefaults.standard.bool(forKey: "openOverview") { meeting = overviewTag }
        }
        .sheet(isPresented: $newProject) { NewProjectSheet { project = $0 } }
        .sheet(item: Binding(get: { model.transfer }, set: { model.transfer = $0 })) { t in
            switch t {
            case let .export(scope): ExportSheet(scope: scope)
            case let .import(zip): ImportSheet(zip: zip)
            }
        }
        // An EarShot zip dropped anywhere on the window opens the import preview.
        .dropDestination(for: URL.self) { urls, _ in importZip(urls) }
        // After an import, show where the calls landed.
        .onChange(of: model.importedProject) {
            if let p = model.importedProject { project = p; meeting = nil; model.importedProject = nil }
        }
    }

    private func importZip(_ urls: [URL]) -> Bool {
        guard let zip = urls.first(where: { $0.pathExtension.lowercased() == "zip" }) else { return false }
        model.transfer = .import(zip)
        return true
    }

    private struct PollKey: Hashable { let project: String?; let revision: Int }

    private var detail: some View {
        Group {
            if boardMode {
                VStack(spacing: 0) {
                    ProjectSwitcher(project: $project, newProject: $newProject, styling: $styling, renaming: $renamingProject, preparing: $preparing,
                                    mainView: $mainView)
                    BoardView(meetings: meetings, showProject: project == ProjectStore.all) { url in
                        meeting = url
                        openedFromBoard = url
                        mainView = .list
                    }
                }
            } else if meeting == overviewTag, let project {
                ProjectOverview(title: project == ProjectStore.all ? "Усі проєкти" : "Огляд проєкту «\(project)»",
                                stats: ProjectStats.compute(meetings, owner: model.settings.ownerName))
            } else if let ref = meetings.first(where: { $0.url == meeting }) {
                MeetingDetailView(ref: ref, backToBoard: ref.url == openedFromBoard ? { mainView = .board } : nil)
            } else {
                ContentUnavailableView("Обери зустріч", systemImage: "text.bubble",
                                       description: Text("Тут з'являться вижимка, транскрипт і учасники."))
            }
        }
        // In the detail column, so «Записати» lands at the trailing end, after the tabs.
        .toolbar { RecordToolbar(model: model) }
    }

    private var sidebar: some View {
        List(selection: $project) {
            Section("Проєкти") {
                ForEach(model.projects.projects.filter { !$0.isInbox }) { p in
                    ProjectRow(name: p.name, icon: p.file?.icon ?? "folder", color: ProjectLook.color(p.file?.color),
                               count: p.meetingCount, onDrop: { drop($0, on: p.name) })
                        .tag(p.name)
                        .contextMenu {
                            Button("Підготуватися до дзвінка") { preparing = p.name }
                            Button("Перейменувати") { renamingProject = p.name }
                            Button("Іконка й колір") { styling = p.name }
                            Divider()
                            Button("Експортувати проєкт") { model.transfer = .export(.project(p.name)) }
                        }
                }
            }
            Section {
                let inbox = model.projects.project(named: ProjectStore.inbox)
                ProjectRow(name: ProjectStore.inbox, icon: "tray", color: nil, count: inbox?.meetingCount ?? 0,
                           onDrop: { drop($0, on: ProjectStore.inbox) })
                    .tag(ProjectStore.inbox)
                Label("Архів", systemImage: "archivebox").badge(model.meetings.archived().count).tag(ProjectStore.archive)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { newProject = true } label: { Label("Новий проєкт", systemImage: "plus") }
                    .buttonStyle(.borderless)
                Spacer()
                TransferMenu(project: nil)
            }
            .padding(10)
        }
        .navigationSplitViewColumnWidth(min: 180, ideal: 210)
    }

    /// Drops dragged calls on a project; the list then refreshes from disk.
    private func drop(_ urls: [URL], on project: String) -> Bool {
        if importZip(urls) { return true }
        let moved = urls.compactMap { model.moveMeeting($0, to: project) }
        if !moved.isEmpty {
            meetings = self.project.map { model.meetings.meetings(in: $0) } ?? []
        }
        return !moved.isEmpty
    }

    private var list: some View {
        meetingList
            .safeAreaInset(edge: .top, spacing: 0) { AttentionBanners() }
            .navigationSplitViewColumnWidth(min: 280, ideal: 320)
    }

    private var meetingList: some View {
        // An empty state must fill the column: otherwise the project bar above it floats to the middle.
        meetingListContent.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var meetingListContent: some View {
        if meetings.isEmpty && project == ProjectStore.archive {
            ContentUnavailableView("Архів порожній", systemImage: "archivebox",
                                   description: Text("Архівуй запис через його меню — він зникне зі списків, але його можна відновити."))
        } else if meetings.isEmpty {
            ContentUnavailableView {
                Label("Зустрічей ще нема", systemImage: "waveform")
            } description: {
                Text("Натисни «Записати» вгорі — або EarShot сам запропонує запис, коли почнеться дзвінок.")
            } actions: {
                // A new Mac starts empty: the backup from the old one is one click away.
                if model.projects.projects.allSatisfy({ $0.meetingCount == 0 }) {
                    Button("Імпортувати архів") { model.pickImport() }
                }
            }
        } else {
            List(selection: $meeting) {
                if project != ProjectStore.archive {
                    Label("Огляд проєкту", systemImage: "chart.bar.xaxis")
                        .padding(.vertical, 6).padding(.horizontal, 8)
                        .tag(overviewTag)
                }
                ForEach(meetings) { ref in
                    MeetingRow(ref: ref, showProject: project == ProjectStore.all || project == ProjectStore.archive).tag(ref.url)
                }
            }
        }
    }

    /// Meetings of the selected project, refreshed every 2 s (status chips follow status.json).
    /// `project` comes in as a value: reading the @State from the task lagged one selection behind.
    private func poll(_ project: String?) async {
        while !Task.isCancelled {
            if let project {
                let fresh = project == ProjectStore.all
                    ? model.projects.projects.flatMap { model.meetings.meetings(in: $0.name) }.sorted { $0.startedAt > $1.startedAt }
                    : project == ProjectStore.archive ? model.meetings.archived()
                    : model.meetings.meetings(in: project)
                if fresh != meetings { meetings = fresh }   // no re-render when nothing changed
                let keep = meeting == overviewTag && project != ProjectStore.archive
                if !keep, meeting == nil || !meetings.contains(where: { $0.url == meeting }) { meeting = meetings.first?.url }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }
}

struct MeetingRow: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    var showProject = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if ref.callStatus != .todo {
                    Image(systemName: ref.callStatus.symbol).foregroundStyle(BoardColors.color(ref.callStatus))
                        .help(ref.callStatus.menuTitle)
                }
                Text(ref.title).font(.body.weight(.medium)).lineLimit(1)
                if ref.commentCount > 0 {
                    Label("\(ref.commentCount)", systemImage: "text.bubble").font(.caption).foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                }
            }
            if showProject, let p = ref.meeting?.project {
                Text(p).font(.caption).foregroundStyle(.tertiary)
            }
            if let subtitle = ref.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            let chip = ref.chip(recordingDir: model.recorder.active?.dir)
            if chip != .done || !ref.faces.isEmpty {
                HStack(spacing: 8) {
                    if !ref.faces.isEmpty { FaceStack(faces: ref.faces) }
                    if chip != .done { ChipView(chip: chip) }
                }
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 8)
        .draggable(ref.url)
        .contextMenu {
            if model.meetings.isArchived(ref.url) {
                Button("Відновити") { model.restoreMeeting(ref.url) }
            } else {
                Button("Перейменувати") { renaming = true }
                StatusMenu(ref: ref)
                Menu("Перемістити в") {
                    ForEach(model.projects.projects.filter { $0.name != ref.meeting?.project }) { p in
                        Button(p.name) { model.moveMeeting(ref.url, to: p.name) }
                    }
                }
                Button("Архівувати") { model.archiveMeeting(ref.url) }
            }
            Button("Експортувати") { model.transfer = .export(.call(ref.url)) }
            Divider()
            Button("Видалити назавжди", role: .destructive) { deleting = true }
        }
        .deleteConfirmation(isPresented: $deleting, ref: ref)
        .sheet(isPresented: $renaming) { RenameMeetingSheet(ref: ref) }
    }

    @State private var renaming = false
    @State private var deleting = false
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

/// «Статус → …» for a call's menus: the same three columns as the board, without the board.
struct StatusMenu: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef

    var body: some View {
        Menu("Статус") {
            ForEach(CallStatus.allCases) { s in
                Toggle(isOn: Binding(get: { ref.callStatus == s }, set: { if $0 { model.setStatus(s, for: ref.url) } })) {
                    Label("\(s.title) · \(s.menuTitle)", systemImage: s.symbol)
                }
            }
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

/// «Підготуватися до дзвінка…» without a detected call (Safari, in person): the same prep card as the record panel.
struct PrepSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: String
    @State private var prep: CallPrep?
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Підготовка до дзвінка · \(project)").font(.headline)
            if let prep {
                CallPrepView(prep: prep, maxTasks: 12)
            } else if loaded {
                Text("У проєкті ще нема оброблених дзвінків — готуватися нема з чого.").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Закрити") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 440)
        .task {
            prep = CallPrep.make(project: project, meetings: model.meetings)
            loaded = true
        }
    }
}

/// «Перейменувати…»: a new name for the project, everywhere it is stored.
struct RenameProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: String
    let renamed: (String) -> Void
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        Form {
            TextField("Нова назва", text: $name).onSubmit(save)
            Text("Папка проєкту й архіву, усі дзвінки та їхні нотатки переїдуть під нову назву. Готові PDF зберігають стару назву в заголовку.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.red).font(.caption) }
            HStack {
                Spacer()
                Button("Скасувати") { dismiss() }
                Button("Перейменувати", action: save).keyboardShortcut(.defaultAction)
                    .disabled(ProjectStore.cleanName(name) == nil || ProjectStore.cleanName(name) == project)
            }
        }
        .padding(20).frame(width: 380)
        .onAppear { name = project }
    }

    private func save() {
        if let new = model.renameProject(project, to: name) {
            renamed(new)
            dismiss()
        } else {
            error = model.moveError
            model.moveError = nil   // shown here, not again in the window's alert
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

extension String: @retroactive Identifiable { public var id: String { self } }

/// A sidebar project that also accepts dragged calls.
struct ProjectRow: View {
    let name: String
    let icon: String
    let color: Color?
    let count: Int
    let onDrop: ([URL]) -> Bool
    @State private var targeted = false

    var body: some View {
        Label {
            Text(name)
        } icon: {
            Image(systemName: icon).foregroundStyle(color ?? .accentColor)
        }
        .badge(count)
        .padding(.vertical, 1)
        .background(targeted ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .dropDestination(for: URL.self) { urls, _ in onDrop(urls) } isTargeted: { targeted = $0 }
    }
}

/// The icons and colours a project can pick; stored by name in `project.json`.
enum ProjectLook {
    static let icons = [
        "folder", "briefcase", "building.2", "person.2", "person.3", "bubble.left.and.bubble.right",
        "phone", "video", "headphones", "waveform", "chart.bar", "chart.line.uptrend.xyaxis",
        "brain", "lightbulb", "hammer", "wrench.and.screwdriver", "terminal", "chevron.left.forwardslash.chevron.right",
        "cross.case", "heart", "graduationcap", "book", "cart", "creditcard",
        "doc.text", "paintpalette", "camera", "airplane", "house", "star", "globe", "shield",
    ]
    static let colors: [(key: String, color: Color)] = [
        ("blue", .blue), ("teal", .teal), ("green", .green), ("yellow", .yellow),
        ("orange", .orange), ("red", .red), ("pink", .pink), ("purple", .purple), ("gray", .gray),
    ]

    static func color(_ key: String?) -> Color? { colors.first { $0.key == key }?.color }
}

struct ProjectLookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: String
    @State private var icon = "folder"
    @State private var color: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Іконка проєкту «\(project)»").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 8), spacing: 6) {
                ForEach(ProjectLook.icons, id: \.self) { name in
                    Button { icon = name } label: {
                        Image(systemName: name).font(.system(size: 16))
                            .foregroundStyle(ProjectLook.color(color) ?? .accentColor)
                            .frame(width: 36, height: 32)
                            .background(icon == name ? Color.accentColor.opacity(0.2) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain).help(name)
                }
            }
            HStack(spacing: 8) {
                ForEach(ProjectLook.colors, id: \.key) { c in
                    Button { color = c.key } label: {
                        Circle().fill(c.color).frame(width: 20, height: 20)
                            .overlay(Circle().stroke(.primary, lineWidth: color == c.key ? 2 : 0).padding(-3))
                    }
                    .buttonStyle(.plain).help(c.key)
                }
            }
            HStack {
                Button("Скинути") { icon = "folder"; color = nil }
                Spacer()
                Button("Скасувати") { dismiss() }
                Button("Зберегти") {
                    try? model.projects.setLook(icon: icon == "folder" ? nil : icon, color: color, for: project)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 360)
        .onAppear {
            let file = model.projects.project(named: project)?.file
            icon = file?.icon ?? "folder"
            color = file?.color
        }
    }
}

/// The compact layout's project picker, above the meeting list: icon, name and count; «Усі» shows every call.
struct ProjectSwitcher: View {
    @Environment(AppModel.self) private var model
    @Binding var project: String?
    @Binding var newProject: Bool
    @Binding var styling: String?
    @Binding var renaming: String?
    @Binding var preparing: String?
    @Binding var mainView: MainViewMode

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Button { project = ProjectStore.all } label: { Label("Усі проєкти", systemImage: "square.stack") }
                Divider()
                ForEach(model.projects.projects) { p in
                    Button { project = p.name } label: {
                        Label("\(p.name)  \(p.meetingCount)", systemImage: icon(p))
                    }
                }
                Divider()
                Button { project = ProjectStore.archive } label: {
                    Label("Архів  \(model.meetings.archived().count)", systemImage: "archivebox")
                }
                Divider()
                Button("Новий проєкт") { newProject = true }
                if project != ProjectStore.all, project != ProjectStore.archive {
                    Button("Запитати про проєкт") {
                        UserDefaults.standard.set(ChatScope.project.rawValue, forKey: "chatScope")
                        UserDefaults.standard.set(MeetingDetailView.Tab.ask.rawValue, forKey: "detailTab")
                    }
                }
                if let current = project, current != ProjectStore.all, current != ProjectStore.archive,
                   current != ProjectStore.inbox {
                    Button("Підготуватися до дзвінка") { preparing = current }
                    Button("Перейменувати «\(current)»") { renaming = current }
                    Button("Іконка й колір «\(current)»") { styling = current }
                }
                Divider()
                if let current = project, current != ProjectStore.all, current != ProjectStore.archive {
                    Button("Експортувати «\(current)»") { model.transfer = .export(.project(current)) }
                }
                Button("Експортувати все") { model.transfer = .export(.all) }
                Button("Імпортувати") { model.pickImport() }
            } label: {
                Label(currentName, systemImage: currentIcon).font(.headline)
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Обрати проєкт")
            Spacer()
            if project != ProjectStore.archive { ViewModePicker(mainView: $mainView) }
            Text("\(count)").font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var current: Project? { model.projects.project(named: project ?? "") }
    private var currentName: String {
        project == ProjectStore.all ? "Усі проєкти" : project == ProjectStore.archive ? "Архів" : (project ?? ProjectStore.inbox)
    }
    private var currentIcon: String {
        project == ProjectStore.all ? "square.stack" : project == ProjectStore.archive ? "archivebox" : current.map(icon) ?? "tray"
    }
    private var count: Int {
        if project == ProjectStore.archive { return model.meetings.archived().count }
        return project == ProjectStore.all ? model.projects.projects.reduce(0) { $0 + $1.meetingCount } : current?.meetingCount ?? 0
    }

    private func icon(_ p: Project) -> String { p.isInbox ? "tray" : p.file?.icon ?? "folder" }
}

extension View {
    /// «Видалити назавжди?» — the folder is removed, not moved to the Trash.
    func deleteConfirmation(isPresented: Binding<Bool>, ref: MeetingRef) -> some View {
        modifier(DeleteConfirmation(isPresented: isPresented, ref: ref))
    }
}

private struct DeleteConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool
    let ref: MeetingRef

    func body(content: Content) -> some View {
        content.confirmationDialog("Видалити «\(ref.subtitle ?? ref.title)» назавжди?", isPresented: $isPresented,
                                   titleVisibility: .visible) {
            Button("Видалити назавжди", role: .destructive) { model.deleteMeeting(ref.url) }
            Button("Скасувати", role: .cancel) {}
        } message: {
            Text("Аудіо, транскрипт, вижимка й чат цього дзвінка зникнуть без можливості відновлення. Щоб просто прибрати його зі списку, архівуй.")
        }
    }
}

enum MainViewMode: String { case list, board }

/// «Список | Дошка».
struct ViewModePicker: View {
    @Binding var mainView: MainViewMode

    var body: some View {
        Picker("Вигляд", selection: $mainView) {
            Image(systemName: "list.bullet").help("Список").tag(MainViewMode.list)
            Image(systemName: "rectangle.split.3x1").help("Дошка").tag(MainViewMode.board)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

/// «Імпорт / експорт» next to «Новий проєкт» in the classic sidebar.
struct TransferMenu: View {
    @Environment(AppModel.self) private var model
    let project: String?

    var body: some View {
        Menu {
            Button("Імпортувати") { model.pickImport() }
            Button("Експортувати все") { model.transfer = .export(.all) }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Імпорт і експорт записів (.zip)")
    }
}
