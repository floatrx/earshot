import AppKit
import SwiftUI

/// The floating «Записати?» panel shown when a call app starts using the mic.
@MainActor
final class RecordPromptPanel {
    private var panel: NSPanel?
    private(set) var base: String?

    func show(base: String, model: AppModel) {
        close()
        self.base = base
        let view = RecordPromptView(base: base, close: { [weak self] in self?.close() }).environment(model)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 150),
                            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: screen.maxX - 340, y: screen.maxY - 170))
        }
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.close()
        panel = nil
        base = nil
    }
}

private struct RecordPromptView: View {
    @Environment(AppModel.self) private var model
    let base: String
    let close: () -> Void
    @State private var project = ProjectStore.inbox

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "record.circle").foregroundStyle(.red).font(.title2)
                VStack(alignment: .leading) {
                    Text("Записати?").font(.headline)
                    Text("\(CallDetector.appName(for: base)) використовує мікрофон").font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("Проєкт", selection: $project) {
                ForEach(projectNames, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Button("Не зараз") {
                    model.dismissCall(base)
                    close()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Записати") {
                    model.startCallRecording(base: base, project: project)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent).tint(.red)
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear { project = model.projects.lastProject(for: base) ?? ProjectStore.inbox }
    }

    private var projectNames: [String] {
        let names = model.projects.projects.map(\.name)
        return names.contains(ProjectStore.inbox) ? names : names + [ProjectStore.inbox]
    }
}
