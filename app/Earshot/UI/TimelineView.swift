import Charts
import SwiftUI

/// «Хто коли говорив»: one lane per speaker over the call. Hover shows the phrase; a click opens the transcript there.
struct TimelineView: View {
    let timeline: CallTimeline
    var marks: [Double] = []
    var playhead: Double?
    var canPlay = false
    let jump: (Double) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hover: (lane: CallTimeline.Lane, span: CallTimeline.Span)?

    private let laneHeight: CGFloat = 20

    private let axisHeight: CGFloat = 22

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Names in their own column: identity never rests on colour alone, and labels never sit on the bars.
            VStack(alignment: .leading, spacing: 0) {
                ForEach(timeline.lanes) { lane in
                    HStack(spacing: 6) {
                        FaceView(face: lane.face, size: 16)
                        Text(lane.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(minutes(lane.talk)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.caption)
                    .frame(height: laneHeight)
                }
            }
            .frame(width: 150)
            chart
        }
        .frame(height: CGFloat(timeline.lanes.count) * laneHeight + axisHeight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Хто коли говорив: \(timeline.lanes.map { "\($0.name) \(minutes($0.talk))" }.joined(separator: ", "))")
    }

    private var chart: some View {
        Chart {
            ForEach(timeline.lanes) { lane in
                ForEach(lane.spans) { span in
                    BarMark(xStart: .value("Початок", span.start), xEnd: .value("Кінець", max(span.end, span.start + 1)),
                            y: .value("Хто", lane.id), height: .fixed(10))
                        .foregroundStyle(SeriesColor.color(lane.slot, scheme))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .opacity(hover == nil || hover?.span == span ? 1 : 0.55)
                }
            }
            ForEach(marks, id: \.self) { t in
                RuleMark(x: .value("Позначка", t))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            }
            if let playhead {
                RuleMark(x: .value("Зараз", playhead)).foregroundStyle(.primary).lineStyle(StrokeStyle(lineWidth: 1.5))
            }
        }
        .chartXScale(domain: 0...max(timeline.duration, 1))
        .chartYScale(domain: timeline.lanes.map(\.id))
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, through: timeline.duration, by: tickStep))) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel { if let t = value.as(Double.self) { Text(CallTimeline.clock(t)).monospacedDigit() } }
            }
        }
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.frame(height: CGFloat(timeline.lanes.count) * laneHeight) }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p): hover = hit(at: p, proxy: proxy, geo: geo)
                        case .ended: hover = nil
                        }
                    }
                    .onTapGesture { p in
                        if let h = hit(at: p, proxy: proxy, geo: geo) { jump(h.span.start) }
                        else if let t = time(at: p, proxy: proxy, geo: geo) { jump(t) }
                    }
                if let hover, let x = proxy.position(forX: hover.span.start), let plot = proxy.plotFrame {
                    tooltip(hover)
                        .fixedSize()
                        .position(x: min(max(geo[plot].minX + x + 120, 130), geo.size.width - 130), y: 0)
                        .offset(y: -18)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func tooltip(_ h: (lane: CallTimeline.Lane, span: CallTimeline.Span)) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(SeriesColor.color(h.lane.slot, scheme)).frame(width: 8, height: 8)
                Text(h.lane.name).font(.caption.weight(.semibold))
                Text("\(CallTimeline.clock(h.span.start))–\(CallTimeline.clock(h.span.end))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Text(String(h.span.text.prefix(140)) + (h.span.text.count > 140 ? "…" : ""))
                .font(.caption).frame(maxWidth: 240, alignment: .leading).lineLimit(3)
            Text(canPlay ? "Клік — слухати звідси й відкрити в транскрипті" : "Клік — відкрити в транскрипті")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(radius: 4, y: 2)
    }

    private func time(at p: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> Double? {
        guard let plot = proxy.plotFrame else { return nil }
        return proxy.value(atX: p.x - geo[plot].minX, as: Double.self)
    }

    /// The span under the pointer; a 4 pt slop so short phrases are easy to hit.
    private func hit(at p: CGPoint, proxy: ChartProxy, geo: GeometryProxy) -> (lane: CallTimeline.Lane, span: CallTimeline.Span)? {
        guard let plot = proxy.plotFrame else { return nil }
        let x = p.x - geo[plot].minX, y = p.y - geo[plot].minY
        guard let id = proxy.value(atY: y, as: String.self), let lane = timeline.lanes.first(where: { $0.id == id }),
              let t0 = proxy.value(atX: x - 4, as: Double.self), let t1 = proxy.value(atX: x + 4, as: Double.self)
        else { return nil }
        return lane.spans.first { $0.end >= t0 && $0.start <= t1 }.map { (lane, $0) }
    }

    /// Round ticks (1, 2, 5, 10, 15, 30 min…) giving at most ~7 labels.
    private var tickStep: Double {
        let steps: [Double] = [30, 60, 120, 300, 600, 900, 1800, 3600, 7200]
        return steps.first { timeline.duration / $0 <= 7 } ?? 7200
    }

    private func minutes(_ s: Double) -> String { s >= 60 ? "\(Int((s / 60).rounded())) хв" : "\(Int(s)) с" }
}
