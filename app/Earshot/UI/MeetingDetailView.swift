import SwiftUI
import WebKit

struct MeetingDetailView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @AppStorage("detailTab") private var tab = Tab.summary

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
                Text(ref.title).font(.title3.weight(.semibold))
                Text([ref.meeting?.project, ref.meeting?.appName].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ChipView(chip: ref.chip(recordingDir: model.recorder.active?.dir))
        }
        .padding(16)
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
        let text = ["transcript-clean.md", "transcript-raw.md"].lazy
            .compactMap { try? String(contentsOf: ref.url.appendingPathComponent($0), encoding: .utf8) }.first
        if let text {
            ScrollView {
                Text(LocalizedStringKey(text)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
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
