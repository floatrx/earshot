import SwiftUI
import WebKit

struct MeetingDetailView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @AppStorage("detailTab") private var tab = Tab.summary
    @State private var renaming = false

    enum Tab: String, CaseIterable { case summary = "summary", transcript, speakers
        var title: String { [.summary: "Вижимка", .transcript: "Транскрипт", .speakers: "Учасники"][self]! }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.bottom, 10)
            Divider()
            switch tab {
            case .summary: summary
            case .transcript: transcript
            case .speakers: SpeakersView(ref: ref)
            }
            Divider()
            footer
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ref.subtitle ?? ref.title).font(.title3.weight(.semibold)).textSelection(.enabled)
                Text([ref.meeting?.project, ref.subtitle == nil ? ref.meeting?.appName : ref.title]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let note = ref.meeting?.description?.nonEmpty {
                    Text(note).font(.callout).foregroundStyle(.secondary).padding(.top, 4).textSelection(.enabled)
                }
            }
            Spacer()
            Button { renaming = true } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless).help("Перейменувати й додати опис")
            ChipView(chip: ref.chip(recordingDir: model.recorder.active?.dir))
        }
        .padding(16)
        .sheet(isPresented: $renaming) { RenameMeetingSheet(ref: ref) }
    }

    @ViewBuilder private var summary: some View {
        let html = ref.url.appendingPathComponent("summary.html")
        if FileManager.default.fileExists(atPath: html.path) {
            HTMLView(url: html)
        } else {
            placeholder("Вижимки ще нема", "Вона з'явиться, щойно обробка дійде до кроку summary.")
        }
    }

    @ViewBuilder private var transcript: some View {
        let url = ["transcript-clean.md", "transcript-raw.md"].map { ref.url.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let url {
            TranscriptView(url: url)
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
            Button("Відкрити папку") { NSWorkspace.shared.open(ref.url) }
            Button("Повторити обробку") { model.runner.enqueue(ref.url, from: "transcribe") }
                .disabled(model.runner.current == ref.url || ref.meeting?.endedAt == nil)
        }
        .padding(12)
    }

    private func placeholder(_ title: String, _ text: String) -> some View {
        ContentUnavailableView(title, systemImage: "hourglass", description: Text(text))
            .frame(maxHeight: .infinity)
    }
}

/// Shows a local HTML file (the pipeline's summary.html).
struct HTMLView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView { WKWebView() }

    func updateNSView(_ view: WKWebView, context: Context) {
        if view.url != url { view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
    }
}

/// A transcript split into turns, so a long call renders lazily instead of as one huge Text.
enum TranscriptDocument {
    struct Turn: Identifiable {
        let id: Int
        let text: AttributedString
        let isHeading: Bool
    }

    static func turns(from text: String) -> [Turn] {
        text.split(separator: "\n", omittingEmptySubsequences: true).enumerated().map { i, raw in
            var line = String(raw)
            let heading = line.hasPrefix("#")
            if heading { line = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) }
            let attributed = (try? AttributedString(markdown: line)) ?? AttributedString(line)
            return Turn(id: i, text: attributed, isHeading: heading)
        }
    }
}

struct TranscriptView: View {
    let url: URL
    @State private var turns: [TranscriptDocument.Turn]?

    var body: some View {
        Group {
            if let turns {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(turns) { t in
                            Text(t.text).font(t.isHeading ? .title3.weight(.semibold) : .body)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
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
}
