import AVFoundation
import SwiftUI

/// Name the speakers of a meeting: listen to their phrases, pick a person and a role, re-generate.
struct SpeakersView: View {
    @Environment(AppModel.self) private var model
    let ref: MeetingRef
    @State private var file: SpeakersFile?
    @State private var choices: [String: SpeakerChoice] = [:]
    @State private var player = SamplePlayer()
    @State private var error: String?

    var body: some View {
        Group {
            if let file {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(file.speakers) { s in
                            if s.id == "ME" { meRow(s) } else { card(s) }
                        }
                    }
                    .padding(16)
                }
                .safeAreaInset(edge: .bottom) { saveBar }
            } else {
                ContentUnavailableView("Учасників ще нема", systemImage: "person.2",
                                       description: Text("Вони з'являться після кроку merge."))
                    .frame(maxHeight: .infinity)
            }
        }
        .task(id: ref.url) { load() }
        .onDisappear { player.stop() }
    }

    private func load() {
        file = try? ContractIO.load(SpeakersFile.self, from: ref.url.appendingPathComponent("speakers.json"))
        choices = [:]
    }

    private var roster: [Person] {
        model.projects.project(named: ref.meeting?.project ?? "")?.file?.people ?? []
    }

    private func meRow(_ s: Speaker) -> some View {
        Label("\(s.name ?? "Я") — власник запису", systemImage: "person.crop.circle.fill")
            .foregroundStyle(.secondary)
    }

    private func card(_ s: Speaker) -> some View {
        let choice = Binding<SpeakerChoice>(
            get: { choices[s.id] ?? SpeakerChoice(id: s.id, name: s.name ?? "", role: s.role) },
            set: { choices[s.id] = $0 })
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(s.isUnknown ? "Невідомий \(s.id)" : (s.name ?? s.id)).font(.headline)
                if s.confirmed {
                    Label("підтверджено", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                } else if s.isUnknown {
                    Text("⚠️ не розпізнано").font(.caption).foregroundStyle(.orange)
                } else {
                    Text("здогадка \(Int(s.confidence * 100))%").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(Int(s.talkSeconds / 60)) хв мовлення").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(s.samples, id: \.self) { sample in
                HStack(alignment: .top) {
                    Button { player.play(ref: ref, sample: sample) } label: {
                        Image(systemName: player.playing == sample ? "stop.circle.fill" : "play.circle.fill")
                    }
                    .buttonStyle(.borderless).font(.title3)
                    Text("«\(sample.text)»").font(.callout).italic()
                }
            }
            HStack {
                PersonPicker(name: choice.name, roster: roster)
                Picker("Роль", selection: choice.role) {
                    Text("—").tag(String?.none)
                    ForEach(Roles.all, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .frame(width: 200)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private var saveBar: some View {
        HStack {
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Spacer()
            Button("Зберегти і перегенерувати", action: save)
                .buttonStyle(.borderedProminent)
                .disabled(changed.isEmpty)
        }
        .padding(12)
        .background(.bar)
    }

    private var changed: [SpeakerChoice] {
        choices.values.filter { c in
            !c.name.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private func save() {
        do {
            try model.meetings.confirmSpeakers(in: ref.url, changed, projects: model.projects) {
                model.runner.enqueue($0, from: $1)
            }
            error = nil
            load()
        } catch {
            self.error = "Не вдалося зберегти учасників."
        }
    }
}

/// A roster menu plus a free-text field for a new person.
private struct PersonPicker: View {
    @Binding var name: String
    let roster: [Person]

    var body: some View {
        HStack(spacing: 6) {
            TextField("Ім'я", text: $name).textFieldStyle(.roundedBorder)
            Menu {
                ForEach(roster) { p in
                    Button(p.role.map { "\(p.name) · \($0)" } ?? p.name) { name = p.name }
                }
                if !roster.isEmpty { Divider() }
                Button("+ Нова людина") { name = "" }
            } label: {
                Image(systemName: "person.2")
            }
            .menuStyle(.borderlessButton)
            .frame(width: 36)
        }
    }
}

/// Plays a speaker's sample from system.m4a, capped at 12 s.
@MainActor @Observable
final class SamplePlayer {
    private var player: AVAudioPlayer?
    private var stopTask: Task<Void, Never>?
    private(set) var playing: Sample?

    func play(ref: MeetingRef, sample: Sample) {
        if playing == sample { stop(); return }
        stop()
        let offset = ref.meeting?.trackStartOffsets["system"] ?? 0
        guard let p = try? AVAudioPlayer(contentsOf: ref.url.appendingPathComponent("system.m4a")) else { return }
        p.currentTime = max(0, sample.start - offset)
        p.play()
        player = p
        playing = sample
        let length = min(sample.end - sample.start, 12)
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        stopTask?.cancel()
        player?.stop()
        player = nil
        playing = nil
    }
}
