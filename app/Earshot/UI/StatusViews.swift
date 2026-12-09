import SwiftUI

struct LevelMeter: View {
    let title: String
    let level: Float

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).frame(width: 56, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(level > 0.9 ? Color.red : Color.green)
                        .frame(width: geo.size.width * CGFloat(min(1, sqrt(level))))
                }
            }
            .frame(height: 6)
        }
    }
}

struct InterruptedList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(model.interrupted) { ref in
            VStack(alignment: .leading, spacing: 4) {
                Label("Запис перервано: \(ref.title)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                Button("Обробити те, що є") { model.processInterrupted(ref) }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(ref.url.isSameFolder(model.recorder.active?.dir))
            }
        }
    }
}

struct MissingToolsBanner: View {
    let missing: [DependencyCheck.Missing]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Не вистачає: \(missing.map(\.name).joined(separator: ", "))", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            ForEach(missing, id: \.self) { m in
                Text(m.install).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .font(.caption)
    }
}

/// Menu-bar symbols, in one place so a test can check they exist (a missing name renders as a blank item).
enum MenuBarSymbols {
    static let idle = "waveform"
    static let processing = "waveform.badge.magnifyingglass"
    static let recording = "record.circle.fill"
}
