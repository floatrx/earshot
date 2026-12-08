import Charts
import SwiftUI

/// «Огляд проєкту»: how much the project talks, who is there, and what it costs.
struct ProjectOverview: View {
    let title: String
    let stats: ProjectStats
    @Environment(\.colorScheme) private var scheme
    @State private var hoverWeek: ProjectStats.Week?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(title).font(.title2.weight(.semibold))
                tiles
                weekly
                if !stats.regulars.isEmpty { regulars }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
    }

    // Four tiles fill the row: one column each, no hole whatever the width.
    private var tiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
            tile("Дзвінків", "\(stats.calls)", "phone")
            tile("Годин розмов", String(format: "%.1f", stats.minutes / 60), "clock")
            tile("Задач у вижимках", "\(stats.tasks)", "checklist")
            tile("Витрати цього місяця", Money.usd(stats.monthUSD), "dollarsign.circle")
        }
    }

    private func tile(_ label: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 26, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var weekly: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Хвилин дзвінків по тижнях").font(.headline)
            Chart(stats.weeks) { w in
                BarMark(x: .value("Тиждень", w.start, unit: .weekOfYear), y: .value("Хвилин", w.minutes))
                    .foregroundStyle(SeriesColor.color(0, scheme))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .opacity(hoverWeek == nil || hoverWeek == w ? 1 : 0.5)
                if let h = hoverWeek, h == w {
                    RuleMark(x: .value("Тиждень", w.start, unit: .weekOfYear))
                        .foregroundStyle(.clear)
                        .annotation(position: .top, overflowResolution: .init(x: .fit, y: .disabled)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Тиждень з \(w.start.formatted(.dateTime.day().month(.abbreviated)))")
                                    .font(.caption2).foregroundStyle(.secondary)
                                Text("\(Int(w.minutes.rounded())) хв").font(.caption.weight(.semibold)).monospacedDigit()
                            }
                            .padding(6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel()
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let p) = phase, let plot = proxy.plotFrame,
                                  let date: Date = proxy.value(atX: p.x - geo[plot].minX) else { hoverWeek = nil; return }
                            hoverWeek = stats.weeks.last { $0.start <= date }
                        }
                }
            }
            .frame(height: 180)
        }
    }

    private var regulars: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Хто найчастіше на дзвінках").font(.headline)
            let top = stats.regulars.first?.calls ?? 1
            ForEach(stats.regulars) { r in
                HStack(spacing: 10) {
                    FaceView(face: r.face, size: 22)
                    Text(r.face.name).frame(width: 140, alignment: .leading).lineLimit(1)
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(SeriesColor.color(0, scheme))
                            .frame(width: max(6, g.size.width * CGFloat(r.calls) / CGFloat(top)), height: 10)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 22)
                    Text("\(r.calls)").monospacedDigit().foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                }
                .font(.callout)
            }
        }
    }
}
