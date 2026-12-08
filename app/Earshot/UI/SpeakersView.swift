import SwiftUI

/// Speakers of a meeting. Task 10 turns this into the naming UI.
struct SpeakersView: View {
    let ref: MeetingRef

    var body: some View {
        let file = try? ContractIO.load(SpeakersFile.self, from: ref.url.appendingPathComponent("speakers.json"))
        if let file {
            List(file.speakers) { s in
                HStack {
                    Text(s.name ?? s.id)
                    if let role = s.role { Text(role).foregroundStyle(.secondary) }
                    Spacer()
                    if s.isUnknown { Text("невідомий").foregroundStyle(.orange).font(.caption) }
                }
            }
        } else {
            ContentUnavailableView("Учасників ще нема", systemImage: "person.2",
                                   description: Text("Вони з'являться після кроку merge."))
                .frame(maxHeight: .infinity)
        }
    }
}
