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
        let view = RecordPromptView(base: base, close: { [weak self] in self?.close() },
                                    fit: { [weak self] size in self?.fit(size) }).environment(model)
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

    /// Grows or shrinks with the prep card, keeping the top-right corner where it was.
    private func fit(_ size: CGSize) {
        guard let panel, size.width > 0, size.height > 0 else { return }
        let old = panel.frame
        let frame = panel.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        panel.setFrame(NSRect(x: old.maxX - frame.width, y: old.maxY - frame.height,
                              width: frame.width, height: frame.height), display: true)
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
    let fit: (CGSize) -> Void
    @State private var project = ProjectStore.inbox
    @State private var prep: CallPrep?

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
            if let prep {
                Divider()
                CallPrepView(prep: prep)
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
        .frame(width: prep == nil ? 320 : 380)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { fit($0) }
        .onAppear { project = model.projects.lastProject(for: base) ?? ProjectStore.inbox }
        .onChange(of: project, initial: true) { prep = CallPrep.make(project: project, meetings: model.meetings) }
    }

    private var projectNames: [String] {
        let names = model.projects.projects.map(\.name)
        return names.contains(ProjectStore.inbox) ? names : names + [ProjectStore.inbox]
    }
}
