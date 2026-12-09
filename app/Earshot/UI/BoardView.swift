import SwiftUI

/// TODO / IN PROGRESS / DONE: every call is a card. A custom drag (not system drag-and-drop) lifts the card,
/// tilts it with the drag speed, opens a gap where it will land and springs it into place.
struct BoardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let meetings: [MeetingRef]
    var showProject = false
    let open: (URL) -> Void

    /// Written but not yet seen by the 2 s poll; keeps a dropped card from snapping back.
    @State private var optimistic: [URL: CallStatus] = [:]
    @State private var drag: Drag?
    @State private var columnFrames: [CallStatus: CGRect] = [:]
    @State private var cardFrames: [URL: CGRect] = [:]
    @State private var burst: URL?

    struct Drag {
        var ref: MeetingRef
        var from: CallStatus
        var origin: CGRect
        var translation: CGSize = .zero
        var tilt: Double = 0
        var target: CallStatus?
        /// Released: the floating card flies to its slot, the real card stays hidden until it lands.
        var landing = false
    }

    private func status(_ ref: MeetingRef) -> CallStatus { optimistic[ref.url] ?? ref.callStatus }

    private var spring: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.74)
    }

    var body: some View {
        Group {
            if meetings.isEmpty {
                ContentUnavailableView("Дзвінків ще нема", systemImage: "rectangle.split.3x1",
                                       description: Text("Кожен запис з'явиться тут карткою в колонці TODO."))
            } else {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(CallStatus.allCases) { column($0) }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) { floatingCard }
        .coordinateSpace(.named("board"))
        .onChange(of: meetings) {
            // The poll caught up with what was written: drop the optimistic entries it confirms.
            optimistic = optimistic.filter { url, s in meetings.first { $0.url == url }.map { $0.callStatus != s } ?? false }
        }
    }

    // MARK: Columns

    private func column(_ s: CallStatus) -> some View {
        let items = meetings.filter { status($0) == s }
        let movingAway = drag.map { !$0.landing && $0.from == s && $0.target != nil && $0.target != s } ?? false
        let incoming = drag.map { !$0.landing && $0.target == s && $0.from != s } ?? false
        let shown = items.count - (movingAway ? 1 : 0) + (incoming ? 1 : 0)
        let gapIndex = incoming ? insertIndex(in: items) : nil
        let targeted = drag.map { !$0.landing && $0.target == s } ?? false
        let color = BoardColors.color(s)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(s.title).font(.subheadline.weight(.semibold))
                Text("\(shown)")
                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .contentTransition(.numericText(value: Double(shown)))
                    .animation(spring, value: shown)
                Spacer()
            }
            .padding(.horizontal, 4)
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, ref in
                        if gapIndex == i { gap.id("gap") }
                        slot(ref)
                    }
                    if let gapIndex, gapIndex >= items.count { gap.id("gap") }
                    if shown == 0 {
                        Text(s == .done ? "Перетягни сюди опрацьовані дзвінки" : "Порожньо")
                            .font(.callout).foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, minHeight: 80)
                    }
                }
                .padding(2)
                .animation(spring, value: gapIndex)
                .animation(spring, value: movingAway)
                .animation(spring, value: items.map(\.id))
            }
            .scrollIndicators(.never)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14).fill(targeted ? color.opacity(0.10) : Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(targeted ? color.opacity(0.7) : .clear, lineWidth: 1.5))
        .shadow(color: targeted ? color.opacity(0.35) : .clear, radius: targeted ? 14 : 0)
        .animation(.snappy(duration: 0.22), value: targeted)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { columnFrames[s] = $0 }
    }

    /// The landing slot: a column is sorted newest first, so the gap opens where the card will really land.
    private func insertIndex(in items: [MeetingRef]) -> Int {
        guard let d = drag else { return 0 }
        return items.firstIndex { $0.startedAt < d.ref.startedAt } ?? items.count
    }

    private var gap: some View {
        let color = BoardColors.color(drag?.target ?? drag?.from ?? .todo)
        return RoundedRectangle(cornerRadius: 12)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .foregroundStyle(color.opacity(0.8))
            .background(RoundedRectangle(cornerRadius: 12).fill(color.opacity(0.07)))
            .frame(height: drag?.origin.height ?? 90)
            .transition(.scale(scale: 0.92).combined(with: .opacity))
    }

    // MARK: Cards

    /// The card's place in its column. It stays in the hierarchy for the whole drag, so the gesture lives on:
    /// over its own column it shows the gap, over another column it folds to nothing.
    private func slot(_ ref: MeetingRef) -> some View {
        let dragged = drag?.ref.url == ref.url
        let folded = dragged && !(drag?.landing ?? false) && drag?.target != nil && drag?.target != drag?.from
        return ZStack {
            if dragged && !(drag?.landing ?? false) {
                gap
            } else {
                BoardCard(ref: ref, showProject: showProject, burst: burst == ref.url)
                    .opacity(dragged ? 0 : 1)   // landing: the floating card is still on its way
            }
        }
        .frame(height: folded ? 0 : nil, alignment: .top)
        .opacity(folded ? 0 : 1)
        .allowsHitTesting(!folded)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { cardFrames[ref.url] = $0 }
        .onTapGesture { open(ref.url) }
        .gesture(dragGesture(ref))
        .contextMenu {
            Button("Відкрити") { open(ref.url) }
            StatusMenu(ref: ref)
        }
    }

    @ViewBuilder private var floatingCard: some View {
        if let d = drag {
            BoardCard(ref: d.ref, showProject: showProject, lifted: true)
                .frame(width: d.origin.width, height: d.origin.height)
                .rotationEffect(.degrees(reduceMotion || d.landing ? 0 : d.tilt))
                .scaleEffect(d.landing ? 1 : (reduceMotion ? 1.02 : 1.04))
                .shadow(color: .black.opacity(d.landing ? 0.05 : 0.28), radius: d.landing ? 2 : 22, y: d.landing ? 1 : 14)
                .offset(x: d.origin.minX + d.translation.width, y: d.origin.minY + d.translation.height)
                .allowsHitTesting(false)
                .transition(.identity)
        }
    }

    private func dragGesture(_ ref: MeetingRef) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
            .onChanged { v in
                if drag == nil {
                    guard let origin = cardFrames[ref.url] else { return }
                    withAnimation(.snappy(duration: 0.18)) { drag = Drag(ref: ref, from: status(ref), origin: origin) }
                }
                guard drag?.landing == false else { return }
                drag?.translation = v.translation
                // Tilt follows the horizontal speed, like a card held by one corner.
                let tilt = max(-4, min(4, v.velocity.width / 220))
                withAnimation(.interactiveSpring(response: 0.25, dampingFraction: 0.7)) { drag?.tilt = tilt }
                let target = columnFrames.first { $0.value.insetBy(dx: -7, dy: -7).contains(v.location) }?.key
                if drag?.target != target { withAnimation(spring) { drag?.target = target } }
            }
            .onEnded { _ in drop() }
    }

    private func drop() {
        guard var d = drag, !d.landing else { return }
        let target = d.target ?? d.from
        let moved = target != d.from
        if moved {
            optimistic[d.ref.url] = target
            if model.setStatus(target, for: d.ref.url) {
                NSHapticFeedbackManager.defaultPerformer.perform(target == .done ? .levelChange : .alignment,
                                                                 performanceTime: .now)
            } else {
                optimistic[d.ref.url] = nil
            }
        }
        d.landing = true
        d.target = nil
        drag = d
        let url = d.ref.url
        Task {
            // One layout pass puts the hidden card in its new slot; then the floating card flies there.
            try? await Task.sleep(for: .milliseconds(40))
            guard var slot = cardFrames[url], let origin = drag?.origin else { drag = nil; return }
            // A slot scrolled out of a long column has no fresh frame: land on the column's visible edge instead.
            if let column = columnFrames[target], !column.intersects(slot) || slot.minY > column.maxY - 40 {
                slot.origin = CGPoint(x: column.minX + 12, y: min(max(slot.minY, column.minY + 40), column.maxY - slot.height - 12))
            }
            withAnimation(spring) {
                drag?.translation = CGSize(width: slot.minX - origin.minX, height: slot.minY - origin.minY)
                drag?.tilt = 0
            }
            // A fixed landing time instead of the animation's completion, which a spring reports late or not at all.
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 220 : 380))
            if drag?.ref.url == url { drag = nil }
            if moved, target == .done, !reduceMotion { celebrate(url) }
        }
    }

    private func celebrate(_ url: URL) {
        burst = url
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            if burst == url { burst = nil }
        }
    }
}

/// One call on the board.
struct BoardCard: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    var showProject = false
    var burst = false
    var lifted = false
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(when).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                if showProject, let p = ref.meeting?.project {
                    Text("· \(p)").font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 0)
                let chip = ref.chip(recordingDir: model.recorder.active?.dir)
                if chip != .done { ChipView(chip: chip) }
            }
            Text(ref.subtitle ?? ref.title)
                .font(.system(size: 13 * model.settings.textScale, weight: .medium))
                .lineLimit(3).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if !ref.faces.isEmpty { FaceStack(faces: ref.faces, size: 20) }
                Spacer(minLength: 0)
                if let p = ref.taskProgress {
                    Label("\(p.done)/\(p.total)", systemImage: p.done == p.total ? "checkmark.square.fill" : "checkmark.square")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(p.done == p.total ? BoardColors.color(.done) : .secondary)
                        .help("Задачі з вижимки: зроблено \(p.done) з \(p.total)")
                }
                if ref.commentCount > 0 {
                    Label("\(ref.commentCount)", systemImage: "text.bubble").labelStyle(.titleAndIcon)
                }
                if let d = ref.duration {
                    Label("\(max(1, Int((d / 60).rounded()))) хв", systemImage: "clock").labelStyle(.titleAndIcon)
                }
            }
            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            if ref.allTasksDone, ref.callStatus != .done, !lifted {
                // Every summary task is checked off: offer the last step.
                Button { withAnimation(.snappy) { _ = model.setStatus(.done, for: ref.url) } } label: {
                    Label("Задачі закриті · в DONE", systemImage: "arrow.right.circle.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(BoardColors.color(.done).opacity(0.15), in: Capsule())
                        .foregroundStyle(BoardColors.color(.done))
                }
                .buttonStyle(.plain)
                .help("Усі задачі з вижимки позначені — перенести дзвінок у DONE")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(lifted ? 0.12 : 0.07)))
        .overlay {
            if burst {
                RoundedRectangle(cornerRadius: 12).strokeBorder(BoardColors.color(.done), lineWidth: 2)
                    .phaseAnimator([0.0, 1.0, 0.0]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 0.35) }
                DoneBurst()
            }
        }
        .shadow(color: .black.opacity(hovering && !lifted ? 0.12 : 0.04), radius: hovering ? 8 : 2, y: hovering ? 4 : 1)
        .scaleEffect(hovering && !lifted ? 1.012 : 1)
        .animation(.snappy(duration: 0.18), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private var when: String {
        guard let m = ref.meeting, let d = ISODate.date(m.startedAt) else { return ref.title }
        return NotesFormat.when(d)
    }
}

/// A ring and eight sparks around a ✓, once, when a card lands in DONE: pop, then fade.
struct DoneBurst: View {
    @State private var pop = false
    @State private var fade = false

    var body: some View {
        let green = BoardColors.color(.done)
        ZStack {
            Circle().stroke(green, lineWidth: 2.5)
                .frame(width: 44, height: 44)
                .scaleEffect(pop ? 2.6 : 0.5).opacity(pop ? 0 : 0.9)
            ForEach(0..<8, id: \.self) { i in
                Capsule().fill(green).frame(width: 9, height: 4)
                    .offset(x: pop ? 58 : 14)
                    .rotationEffect(.degrees(Double(i) * 45 + 22.5))
                    .opacity(pop ? 0 : 1)
            }
            Image(systemName: "checkmark.circle.fill").font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white, green)
                .shadow(color: green.opacity(0.6), radius: 10)
                .scaleEffect(pop ? 1 : 0.2)
                .opacity(fade ? 0 : 1)
        }
        .allowsHitTesting(false)
        .task {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { pop = true }
            try? await Task.sleep(for: .seconds(0.65))
            withAnimation(.easeOut(duration: 0.35)) { fade = true }
        }
    }
}
