import AppKit
import SwiftUI

/// Participant faces: the Notionists set bundled with the pipeline, picked by the same FNV-1a hash as
/// `pipeline/earshot/avatars.py` (pinned by the shared fixture `avatar-index.json`).
@MainActor
enum Avatars {
    nonisolated static let count = 64
    /// The pipeline dir's asset folder; the app points it at the configured pipeline at launch.
    static var directory = AppSettings.defaultPipelineDir()
        .appendingPathComponent("earshot/assets/avatars")
    private static var cache: [Int: NSImage] = [:]

    nonisolated static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    nonisolated static func index(for name: String) -> Int {
        var h: UInt32 = 2_166_136_261
        for b in key(name).utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return Int(h % UInt32(count))
    }

    /// The directory's face wins, then an older per-project choice, then the name hash.
    nonisolated static func face(for name: String, people: [Teammate] = [], roster: [Person] = []) -> Int {
        if let i = people.first(where: { $0.matches(name) })?.avatar { return ((i % count) + count) % count }
        if let i = roster.first(where: { key($0.name) == key(name) })?.avatar { return ((i % count) + count) % count }
        return index(for: name)
    }

    static func image(_ i: Int) -> NSImage? {
        if let img = cache[i] { return img }
        let url = directory.appendingPathComponent(String(format: "%02d.svg", i))
        guard let img = NSImage(contentsOf: url) else { return nil }
        cache[i] = img
        return img
    }
}

/// A named participant's face in the list and the speakers tab.
struct Face: Hashable {
    let name: String
    let index: Int?   // nil → an unknown speaker («?»)
    var isOwner = false   // the mic owner (speaker ME): left out of «who is on the calls»
}

/// A face in a light circle; «?» for an unknown speaker.
struct FaceView: View {
    let face: Face
    var size: CGFloat = 40

    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.914, green: 0.914, blue: 0.918))
            if let i = face.index, let img = Avatars.image(i) {
                Image(nsImage: img).resizable().scaledToFit()
            } else {
                Text("?").font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(.gray)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .help(face.name)
        .accessibilityLabel(face.name)
    }
}

/// Up to four overlapping faces, then «+N».
struct FaceStack: View {
    let faces: [Face]
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: -size * 0.3) {
            ForEach(Array(faces.prefix(4).enumerated()), id: \.offset) { _, f in
                FaceView(face: f, size: size)
                    .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
            }
            if faces.count > 4 {
                Text("+\(faces.count - 4)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, size * 0.4)
            }
        }
    }
}
