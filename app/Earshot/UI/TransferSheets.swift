import SwiftUI
import UniformTypeIdentifiers

/// «Експорт»: how many calls and megabytes, what stays out, the private-files checkbox, then a save panel.
struct ExportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let scope: ExportScope
    @State private var plan: ExportImport.ExportPlan?
    @State private var includePrivate = false
    @State private var phase = Phase.ready
    @State private var saved: URL?
    @State private var error: String?

    private enum Phase { case ready, working, done }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "square.and.arrow.up").font(.headline)
            if let plan {
                summary(plan)
            } else {
                ProgressView().controlSize(.small)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            buttons
        }
        .padding(20).frame(width: 420)
        .task {
            // A one-call export is usually for a colleague; a project or everything is usually a backup.
            if case .call = scope { includePrivate = false } else { includePrivate = true }
            let scope = scope, root = model.meetings.root, busy = model.busyFolderKeys
            plan = await Task.detached { ExportImport.plan(scope, root: root) { busy.contains($0.folderKey) } }.value
        }
        .interactiveDismissDisabled(phase == .working)
    }

    private var title: String {
        switch scope {
        case let .call(url):
            "Експорт дзвінка «\(model.meetings.load(url)?.subtitle ?? url.lastPathComponent)»"
        case let .project(name): "Експорт проєкту «\(name)»"
        case .all: "Експорт усіх записів"
        }
    }

    @ViewBuilder private func summary(_ plan: ExportImport.ExportPlan) -> some View {
        if plan.calls.isEmpty {
            Text("Нема оброблених дзвінків для експорту.").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Text(Self.calls(plan.calls.count)).fontWeight(.semibold)
                Text("·")
                Text(ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)).monospacedDigit()
                if plan.projects.count > 1 { Text("· \(plan.projects.count) проєкти") }
            }
            Text("З аудіо, транскриптами, вижимками й учасниками.").font(.callout).foregroundStyle(.secondary)
        }
        if !plan.skipped.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("Не ввійдуть (\(plan.skipped.count)):").font(.callout)
                ForEach(plan.skipped.prefix(4), id: \.self) { s in
                    Text("• \(s.name) — \(s.reason)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if plan.skipped.count > 4 {
                    Text("ще \(plan.skipped.count - 4)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        if !plan.calls.isEmpty {
            Toggle(isOn: $includePrivate) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Включити мої замітки й чат")
                    Text("Замітки, статус на дошці, закриті задачі й історія AI-чату. Вимкни, якщо архів для колеги.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(phase != .ready)
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack {
            if phase == .working {
                ProgressView().controlSize(.small)
                Text("Пакую…").foregroundStyle(.secondary)
            } else if phase == .done, let saved {
                Label("Збережено", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(BoardColors.color(.done)).help(saved.path)
            }
            Spacer()
            switch phase {
            case .ready:
                Button("Скасувати") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Зберегти…", action: save).keyboardShortcut(.defaultAction)
                    .disabled(plan?.calls.isEmpty ?? true)
            case .working:
                EmptyView()
            case .done:
                Button("Показати у Finder") { if let saved { NSWorkspace.shared.activateFileViewerSelecting([saved]) } }
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func save() {
        guard let plan else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        phase = .working
        error = nil
        let scope = scope, root = model.meetings.root, includePrivate = includePrivate
        Task {
            do {
                try await Task.detached {
                    try ExportImport.export(plan, scope: scope, root: root, includePrivate: includePrivate, to: url)
                }.value
                saved = url
                phase = .done
            } catch {
                self.error = "Не вдалося зберегти: \(error.localizedDescription)"
                phase = .ready
            }
        }
    }

    /// «EarShot · Acme Mobile · 2026-12-11.zip».
    private var fileName: String {
        let date = Date().formatted(.iso8601.year().month().day())
        let what: String
        switch scope {
        case let .call(url): what = url.deletingLastPathComponent().lastPathComponent + " · " + url.lastPathComponent
        case let .project(name): what = name
        case .all: what = "усі записи"
        }
        return "EarShot · \(what) · \(date).zip".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    static func calls(_ n: Int) -> String {
        let mod10 = n % 10, mod100 = n % 100
        let word = mod10 == 1 && mod100 != 11 ? "дзвінок"
            : (2...4).contains(mod10) && !(12...14).contains(mod100) ? "дзвінки" : "дзвінків"
        return "\(n) \(word)"
    }
}

/// «Імпорт»: what the zip holds per project, what is skipped and why, then the report.
struct ImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let zip: URL
    @State private var plan: ExportImport.ImportPlan?
    @State private var report: ExportImport.ImportReport?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Імпорт «\(zip.lastPathComponent)»", systemImage: "square.and.arrow.down")
                .font(.headline).lineLimit(1).truncationMode(.middle)
            if let report {
                reportView(report)
            } else if let plan {
                preview(plan)
            } else if error == nil {
                HStack { ProgressView().controlSize(.small); Text("Розпаковую й перевіряю…").foregroundStyle(.secondary) }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            buttons
        }
        .padding(20).frame(width: 440)
        .task {
            let zip = zip, root = model.meetings.root
            do {
                plan = try await Task.detached { try ExportImport.inspect(zip, root: root) }.value
            } catch {
                self.error = error.localizedDescription
            }
        }
        .onDisappear { if report == nil { plan?.discard() } }
        .interactiveDismissDisabled(working)
    }

    @ViewBuilder private func preview(_ plan: ExportImport.ImportPlan) -> some View {
        let date = ISODate.date(plan.manifest.exportedAt).map { NotesFormat.when($0) } ?? plan.manifest.exportedAt
        Text("Експортовано \(date) · \(plan.manifest.includesPrivate ? "із замітками й чатом" : "без заміток і чату")")
            .font(.callout).foregroundStyle(.secondary)
        let projects = Dictionary(grouping: plan.calls, by: \.entry.project).sorted { $0.key < $1.key }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(projects, id: \.key) { name, calls in
                    let new = calls.filter { $0.skip == nil }.count
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        let look = try? ContractIO.load(ProjectFile.self,
                                                        from: plan.folder.appendingPathComponent(name).appendingPathComponent("project.json"))
                        Image(systemName: name == ProjectStore.inbox ? "tray" : look?.icon ?? "folder")
                            .foregroundStyle(ProjectLook.color(look?.color) ?? .secondary)
                        Text(name).fontWeight(.medium)
                        if plan.newProjects.contains(name) {
                            Text("новий проєкт").font(.caption).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        Text(new > 0 ? "+\(ExportSheet.calls(new))" : "нічого нового")
                            .foregroundStyle(new > 0 ? .primary : .secondary).monospacedDigit()
                    }
                    let reasons = Dictionary(grouping: calls.compactMap(\.skip), by: { $0 })
                    ForEach(reasons.keys.sorted(), id: \.self) { reason in
                        Text("пропуск: \(reasons[reason]!.count) — \(reason)")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 22)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 240).fixedSize(horizontal: false, vertical: true)
        Text("Дзвінки, які вже є, не перезаписуються. Твої проєкти й обличчя людей лишаються як є.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func reportView(_ r: ExportImport.ImportReport) -> some View {
        Label("Імпортовано \(ExportSheet.calls(r.imported))", systemImage: "checkmark.circle.fill")
            .foregroundStyle(BoardColors.color(.done)).font(.body.weight(.semibold))
        if r.skipped > 0 { Text("Пропущено: \(r.skipped)").foregroundStyle(.secondary) }
        if !r.newProjects.isEmpty {
            Text("Нові проєкти: \(r.newProjects.joined(separator: ", "))").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var buttons: some View {
        HStack {
            if working {
                ProgressView().controlSize(.small)
                Text("Імпортую…").foregroundStyle(.secondary)
            }
            Spacer()
            if report != nil {
                Button("Готово") {
                    model.importedProject = report?.projects.first
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            } else if !working {
                Button("Скасувати") { dismiss() }.keyboardShortcut(.cancelAction)
                let count = plan?.toImport.count ?? 0
                Button(count > 0 ? "Імпортувати \(count)" : "Імпортувати", action: run)
                    .keyboardShortcut(.defaultAction).disabled(count == 0)
            }
        }
    }

    private func run() {
        guard let plan else { return }
        working = true
        error = nil
        let root = model.meetings.root
        Task {
            do {
                report = try await Task.detached { try ExportImport.apply(plan, root: root) }.value
                model.didImport()
            } catch {
                self.error = "Імпорт не вдався: \(error.localizedDescription)"
                self.plan = nil     // its temp folder is gone; no second try on the same plan
                model.didImport()   // whatever landed before the error shows up
            }
            working = false
        }
    }
}
