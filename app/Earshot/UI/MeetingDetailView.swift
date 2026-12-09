import SwiftUI
import WebKit

struct MeetingDetailView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @AppStorage("detailTab") private var tab = Tab.summary
    @State private var renaming = false
    @State private var timeline: CallTimeline?
    @State private var jumpTo: Double?
    @AppStorage("showTimeline") private var showTimeline = true
    @State private var deleting = false
    @State private var copied = false
    /// Narrow detail column: the tabs fold into one menu so «Записати» never lands in the toolbar overflow.
    @State private var compactTabs = false
    @State private var player = CallPlayer()
    /// Set when the call was opened from the board: shows «← Дошка».
    var backToBoard: (() -> Void)? = nil

    /// What this call cost (transcription + paid LLM), nil before anything was paid.
    private var cost: Double? {
        let s = UsageSummary.of(UsageSummary.entries(in: ref.url))
        return s.totalUSD > 0 ? s.totalUSD : nil
    }

    enum Tab: String, CaseIterable { case summary = "summary", transcript, speakers, notes, ask
        var title: String {
            [.summary: "Вижимка", .transcript: "Транскрипт", .speakers: "Учасники", .notes: "Замітки", .ask: "Запитати"][self]!
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let timeline, showTimeline {
                TimelineView(timeline: timeline, marks: marks, playhead: player.isActive ? player.position : nil,
                             canPlay: player.available) { t in
                    jumpTo = t
                    tab = .transcript
                    player.play(from: t)
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            Divider()
            switch tab {
            case .summary: summary
            case .transcript: transcript
            case .speakers: SpeakersView(ref: ref)
            case .notes: NotesView(ref: ref)
            case .ask: ChatView(ref: ref)
            }
            if player.isActive {
                Divider()
                PlayerBar(player: player, marks: marks)
            }
            Divider()
            footer
        }
        .onAppear { player.load(ref.url, meeting: ref.meeting) }
        .onChange(of: ref.url) { player.load(ref.url, meeting: ref.meeting) }
        // The m4a files appear only after the pipeline's encode step: look again as the status moves on.
        .onChange(of: ref.status) { if !player.available { player.close(); player.load(ref.url, meeting: ref.meeting) } }
        .onDisappear { player.close() }
        .onGeometryChange(for: Bool.self) { $0.size.width < 900 } action: { compactTabs = $0 }
        .task(id: ref.url) {
            let url = ref.url, people = model.people.people, roster = model.meetings.roster(of: ref.meeting?.project ?? "")
            timeline = await Task.detached { CallTimeline.load(meeting: url, people: people, roster: roster) }.value
        }
        .toolbar {
            // The tabs sit in the window toolbar, on one line with the project picker and «Записати».
            ToolbarItem(placement: .principal) {
                if compactTabs {
                    Picker("Вкладка", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden().fixedSize()
                    .padding(.horizontal, 6)
                } else {
                    Picker("Вкладка", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    // Five tabs: the small size keeps «Записати» and ⚙︎ out of the toolbar's overflow menu.
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                    // Air between the first / last segment and the toolbar capsule's edge.
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            if let backToBoard {
                Button(action: backToBoard) { Label("Дошка", systemImage: "chevron.left") }
                    .buttonStyle(.borderless).help("Назад до дошки")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.subtitle ?? ref.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                Text(([ref.meeting?.project, ref.subtitle == nil ? ref.meeting?.appName : ref.title]
                    + [cost.map { "≈ " + Money.usd($0) }]).compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let note = ref.meeting?.description?.nonEmpty {
                    Text(note).font(.callout).foregroundStyle(.secondary).padding(.top, 4).textSelection(.enabled)
                }
            }
            Spacer()
            if model.meetings.isArchived(ref.url) {
                Label("В архіві", systemImage: "archivebox").font(.caption).foregroundStyle(.secondary)
                Button("Відновити") { model.restoreMeeting(ref.url) }.controlSize(.small)
            } else {
                Button { renaming = true } label: { Image(systemName: "pencil") }
                    .buttonStyle(.borderless).help("Перейменувати й додати опис")
            }
            if timeline != nil {
                Button { withAnimation(.snappy) { showTimeline.toggle() } } label: {
                    Image(systemName: showTimeline ? "chart.bar.xaxis" : "chart.bar.xaxis")
                        .foregroundStyle(showTimeline ? Color.accentColor : .secondary)
                }
                .buttonStyle(.borderless).help(showTimeline ? "Сховати «хто коли говорив»" : "Показати «хто коли говорив»")
            }
            Menu {
                if !model.meetings.isArchived(ref.url) {
                    StatusMenu(ref: ref)
                    Divider()
                    Button("Архівувати") { model.archiveMeeting(ref.url) }
                }
                Button("Видалити назавжди…", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Архівувати або видалити")
            ChipView(chip: ref.chip(recordingDir: model.recorder.active?.dir))
        }
        .padding(16)
        .sheet(isPresented: $renaming) { RenameMeetingSheet(ref: ref) }
        .deleteConfirmation(isPresented: $deleting, ref: ref)
    }

    @ViewBuilder private var summary: some View {
        let html = ref.url.appendingPathComponent("summary.html")
        if FileManager.default.fileExists(atPath: html.path) {
            HTMLView(url: html, zoom: model.settings.textScale)
        } else {
            placeholder("Вижимки ще нема", "Вона з'явиться, щойно обробка дійде до кроку summary.")
        }
    }

    @ViewBuilder private var transcript: some View {
        let url = ["transcript-clean.md", "transcript-raw.md"].map { ref.url.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let url {
            TranscriptView(url: url, jumpTo: $jumpTo, marks: marks,
                           playhead: player.isActive ? player.position : nil,
                           play: player.available ? { player.play(from: $0) } : nil)
        } else {
            placeholder("Транскрипту ще нема", "Він з'явиться після кроку merge.")
        }
    }

    private var footer: some View {
        HStack {
            if let failed = ref.status?.failed {
                Label("Помилка на кроці \(failed.step)\(failed.status.retryable == true ? " — повторю сам" : "")",
                      systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.red)
            }
            Spacer()
            if copied { Text("Скопійовано").font(.caption).foregroundStyle(.secondary).transition(.opacity) }
            Menu {
                ForEach(AIHandoff.Kind.allCases, id: \.self) { kind in
                    Button(kind.title) { copyForAI(kind) }
                }
            } label: {
                Label("Скопіювати для AI", systemImage: "sparkles")
            } primaryAction: {
                copyForAI(.full)
            }
            .fixedSize()
            .disabled(!FileManager.default.fileExists(atPath: ref.url.appendingPathComponent("summary.md").path))
            .help("Промпт зі шляхами до вижимки, розмови й моїх коментарів — встав його в сесію Claude")
            Button("Відкрити папку") { NSWorkspace.shared.open(ref.url) }
            Button("Повторити обробку") { model.runner.enqueue(ref.url, from: "transcribe") }
                .disabled(ref.url.isSameFolder(model.runner.current) || ref.meeting?.endedAt == nil || model.meetings.isArchived(ref.url))
        }
        .padding(12)
    }

    private func copyForAI(_ kind: AIHandoff.Kind) {
        let file = try? ContractIO.load(SpeakersFile.self, from: ref.url.appendingPathComponent("speakers.json"))
        let people = (file?.speakers ?? []).compactMap { s -> String? in
            guard let name = s.name?.nonEmpty, !s.isUnknown else { return nil }
            return s.role.map { "\(name) (\($0))" } ?? name
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AIHandoff.text(for: ref, people: people, kind: kind), forType: .string)
        withAnimation { copied = true }
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation { copied = false } }
    }

    private var marks: [Double] { ref.meeting?.marks ?? [] }

    private func placeholder(_ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: "hourglass", description: Text(text))
            .frame(maxHeight: .infinity)
    }
}

/// Shows a local HTML file (the pipeline's summary.html).
struct HTMLView: NSViewRepresentable {
    let url: URL
    var zoom: Double = 1

    func makeNSView(context: Context) -> WKWebView { WKWebView() }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.url != url { view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
        if view.pageZoom != zoom { view.pageZoom = zoom }
    }
}

/// A transcript split into turns, so a long call renders lazily instead of as one huge Text.
enum TranscriptDocument {
    struct Turn: Identifiable {
        let id: Int
        let text: AttributedString
        let isHeading: Bool
        var seconds: Double? = nil   // from a leading «**[mm:ss]» or «**[h:mm:ss]»
    }

    static func seconds(of line: String) -> Double? {
        guard let open = line.firstIndex(of: "["), let close = line[open...].firstIndex(of: "]"),
              line.distance(from: line.startIndex, to: open) <= 3 else { return nil }
        let parts = line[line.index(after: open)..<close].split(separator: ":").compactMap { Double($0) }
        guard parts.count >= 2 else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    /// The turns that cover the given seconds: for each, the last timed turn starting at or before it.
    static func turnIDs(for seconds: [Double], in turns: [Turn]) -> Set<Int> {
        Set(seconds.compactMap { t in turns.last(where: { ($0.seconds ?? .infinity) <= t })?.id })
    }

    static func turns(from text: String) -> [Turn] {
        text.split(separator: "\n", omittingEmptySubsequences: true).enumerated().map { i, raw in
            var line = String(raw)
            let heading = line.hasPrefix("#")
            if heading { line = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) }
            let attributed = (try? AttributedString(markdown: line)) ?? AttributedString(line)
            return Turn(id: i, text: attributed, isHeading: heading, seconds: seconds(of: line))
        }
    }
}

struct TranscriptView: View {
    @Environment(AppModel.self) private var model
    let url: URL
    @Binding var jumpTo: Double?
    var marks: [Double] = []
    var playhead: Double?
    var play: ((Double) -> Void)?
    @State private var turns: [TranscriptDocument.Turn]?
    @State private var highlighted: Int?
    @State private var hovered: Int?

    var body: some View {
        Group {
            if let turns {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            let marked = TranscriptDocument.turnIDs(for: marks, in: turns)
                            let playing = playhead.flatMap { TranscriptDocument.turnIDs(for: [$0], in: turns).first }
                            ForEach(turns) { t in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    if marked.contains(t.id) {
                                        Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.orange)
                                            .help("Позначено під час запису")
                                    }
                                    Text(t.text).font(.system(size: (t.isHeading ? 17 : 13) * model.settings.textScale,
                                                              weight: t.isHeading ? .semibold : .regular))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if let play, let s = t.seconds, hovered == t.id {
                                        Button { play(s) } label: { Image(systemName: "play.circle.fill").font(.title3) }
                                            .buttonStyle(.borderless).help("Слухати з цього місця")
                                    }
                                }
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(background(t.id, playing: playing), in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .onHover { inside in
                                    if inside { hovered = t.id } else if hovered == t.id { hovered = nil }
                                }
                                .id(t.id)
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: jumpTo, initial: true) { scroll(proxy) }
                    .onChange(of: turns.count) { scroll(proxy) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let url = url
            turns = await Task.detached {
                TranscriptDocument.turns(from: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            }.value
        }
    }

    private func background(_ id: Int, playing: Int?) -> Color {
        if highlighted == id { return Color.accentColor.opacity(0.18) }
        if playing == id { return Color.accentColor.opacity(0.10) }
        return hovered == id && play != nil ? Color.secondary.opacity(0.06) : .clear
    }

    /// Scrolls to the turn that covers `jumpTo` (the last one starting at or before it) and flashes it.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let t = jumpTo, let turns else { return }
        let target = turns.last(where: { ($0.seconds ?? .infinity) <= t + 1 }) ?? turns.first { $0.seconds != nil }
        guard let target else { return }
        withAnimation(.snappy) { proxy.scrollTo(target.id, anchor: .top) }
        highlighted = target.id
        jumpTo = nil
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation { highlighted = nil } }
    }
}
