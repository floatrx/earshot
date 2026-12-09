import SwiftUI

/// The call player under the transcript: play / pause, time, a scrubber with the owner's bookmarks, close.
struct PlayerBar: View {
    let player: CallPlayer
    var marks: [Double] = []
    @State private var scrub: Double?

    var body: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .buttonStyle(.borderless).keyboardShortcut(.space, modifiers: [.option])
            .help(player.isPlaying ? "Пауза (⌥␣)" : "Грати (⌥␣)")
            Text(CallTimeline.clock(scrub ?? player.position)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { scrub ?? player.position }, set: { scrub = $0 }),
                   in: 0...max(player.duration, 1)) { editing in
                if !editing, let s = scrub { player.seek(s); scrub = nil }
            }
            .overlay(alignment: .leading) { markTicks }
            Text(CallTimeline.clock(player.duration)).monospacedDigit().foregroundStyle(.secondary)
            Button { player.close() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Закрити плеєр")
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    /// 🔖 positions over the scrubber track; a click jumps there.
    private var markTicks: some View {
        GeometryReader { geo in
            ForEach(marks, id: \.self) { t in
                Image(systemName: "bookmark.fill").font(.system(size: 8)).foregroundStyle(.orange)
                    .position(x: 8 + (geo.size.width - 16) * t / max(player.duration, 1), y: -2)
                    .onTapGesture { player.play(from: t) }
                    .help("Позначка \(CallTimeline.clock(t))")
            }
        }
    }
}
