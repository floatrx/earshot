import Foundation
import SwiftUI

/// The categorical palette (dataviz reference instance, validated for both modes): fixed order, never cycled.
enum SeriesColor {
    private static let light: [UInt32] = [0x257de0, 0xf47230, 0x00b894, 0xf2a600, 0xee7fac, 0x008a17, 0x6a4ce2, 0xec4647]
    private static let dark: [UInt32] = [0x338ced, 0xe76624, 0x00a888, 0xd28e05, 0xe24d8b, 0x0aac23, 0x9887ef, 0xeb6263]
    static let count = 8

    /// Slot `i` (0-based); past the palette the series folds into a neutral gray («Інші»).
    static func color(_ i: Int, _ scheme: ColorScheme) -> Color {
        guard i >= 0, i < count else { return .gray }
        let hex = (scheme == .dark ? dark : light)[i]
        return Color(red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                     blue: Double(hex & 0xff) / 255)
    }
}

/// Who spoke when: one lane per speaker, built from the merged segments (`work/segments.json`).
struct CallTimeline: Equatable {
    struct Span: Equatable, Identifiable {
        let id: Int
        let start: Double
        let end: Double
        let text: String
    }
    struct Lane: Equatable, Identifiable {
        let id: String          // speaker id
        let name: String
        let face: Face
        let slot: Int           // palette slot; ≥ SeriesColor.count → gray
        var spans: [Span]
        var talk: Double { spans.reduce(0) { $0 + $1.end - $1.start } }
    }

    let lanes: [Lane]
    let duration: Double

    private struct Segment: Decodable { let start: Double; let end: Double; let speaker: String; let text: String }

    /// Nil when the call has no merged segments yet. Spans closer than `joinGap` merge into one mark.
    static func load(meeting url: URL, people: [Teammate], roster: [Person], joinGap: Double = 1.5) -> CallTimeline? {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("work/segments.json")),
              let segs = try? JSONDecoder().decode([Segment].self, from: data), !segs.isEmpty else { return nil }
        let speakers = (try? ContractIO.load(SpeakersFile.self, from: url.appendingPathComponent("speakers.json")))?.speakers ?? []
        let byId = Dictionary(speakers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var spansBy: [String: [Span]] = [:]
        for (i, s) in segs.sorted(by: { $0.start < $1.start }).enumerated() where s.end > s.start {
            var list = spansBy[s.speaker, default: []]
            if let last = list.last, s.start - last.end <= joinGap {
                list[list.count - 1] = Span(id: last.id, start: last.start, end: max(last.end, s.end),
                                            text: last.text + " " + s.text)
            } else {
                list.append(Span(id: i, start: s.start, end: s.end, text: s.text))
            }
            spansBy[s.speaker] = list
        }
        // ME first, then by talk time: the most present speakers get the first palette slots.
        let ids = spansBy.keys.sorted { a, b in
            if a == "ME" || b == "ME" { return a == "ME" }
            let ta = spansBy[a]!.reduce(0) { $0 + $1.end - $1.start }, tb = spansBy[b]!.reduce(0) { $0 + $1.end - $1.start }
            return ta > tb
        }
        var lanes: [Lane] = []
        var unknown = 0
        for (i, id) in ids.enumerated() {
            let sp = byId[id]
            let named = sp.flatMap { $0.isUnknown ? nil : $0.name?.nonEmpty }
            let name: String
            if let named { name = named } else if id == "ME" { name = "Я" } else {
                unknown += 1
                name = "Спікер \(Character(UnicodeScalar(64 + min(unknown, 26))!))"
            }
            let face = Face(name: name, index: named.map { Avatars.face(for: $0, people: people, roster: roster) })
            lanes.append(Lane(id: id, name: name, face: face, slot: i, spans: spansBy[id]!))
        }
        let duration = segs.map(\.end).max() ?? 0
        return CallTimeline(lanes: lanes, duration: duration)
    }

    /// "03:05" or "1:02:10".
    static func clock(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }
}
