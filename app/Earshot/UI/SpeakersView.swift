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
    @State private var known: [Person] = []
    @State private var typing: Set<String> = []
    @State private var faceVersion = 0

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
        typing = []
        // A face chosen for the owner puts them in the roster; they are never a candidate for another speaker.
        let owner = file?.speakers.first { $0.id == "ME" }?.name.map(Avatars.key)
        known = model.meetings.knownPeople(in: ref.meeting?.project ?? "", projects: model.projects,
                                           people: model.people.people)
            .filter { Avatars.key($0.name) != owner }
    }

    private func meRow(_ s: Speaker) -> some View {
        HStack(spacing: 10) {
            faceView(s).id(faceVersion)
            Text("\(s.name ?? "Я") — власник запису").foregroundStyle(.secondary)
        }
    }

    /// The speaker's face; «Інше обличчя» steps to the next one and remembers it in the project roster.
    private func faceView(_ s: Speaker) -> some View {
        let name = s.isUnknown ? nil : s.name?.nonEmpty
        let index = name.map { model.people.face(for: $0, roster: roster) }
        return FaceButton(face: Face(name: name ?? "Невідомий", index: index)) { picked in
            guard let name else { return }
            do {
                try model.people.setAvatar(picked, for: name)
                faceVersion += 1
            } catch {
                self.error = "Не вдалося зберегти обличчя."
            }
        }
        .contextMenu {
            if let name, let index {
                Button("Інше обличчя") { nextFace(name, current: index) }
            }
        }
    }

    private var roster: [Person] { model.meetings.roster(of: ref.meeting?.project ?? "") }

    private func nextFace(_ name: String, current: Int) {
        do {
            try model.people.setAvatar((current + 1) % Avatars.count, for: name)
            faceVersion += 1
        } catch {
            self.error = "Не вдалося зберегти обличчя."
        }
    }

    private func card(_ s: Speaker) -> some View {
        let choice = Binding<SpeakerChoice>(
            get: { choices[s.id] ?? SpeakerChoice(id: s.id, name: s.name ?? "", role: s.role) },
            set: { choices[s.id] = $0 })
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                faceView(s).id(faceVersion)
                Text(s.isUnknown ? "Невідомий \(s.id)" : (s.name ?? s.id)).font(.headline)
                if s.confirmed {
                    Label("підтверджено", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(.green)
                } else if s.isUnknown {
                    Text("⚠️ не розпізнано").font(.caption).foregroundStyle(.orange)
                } else {
                    Text("здогадка \(Int(s.confidence * 100))%").font(.caption).foregroundStyle(.secondary)
                    if choices[s.id] == nil, let guess = s.name {
                        Button("✓ Так, це \(guess)") {
                            choices[s.id] = SpeakerChoice(id: s.id, name: guess, role: s.role)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                    }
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
                    Text("«\(sample.text)»").font(.system(size: 13 * model.settings.textScale))
                }
            }
            HStack(spacing: 10) {
                PersonMenu(choice: choice, known: known, typing: typingBinding(s.id))
                Picker("Роль", selection: choice.role) {
                    Text("—").tag(String?.none)
                    ForEach(Roles.all, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                .frame(width: 210)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
    }

    private func typingBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { typing.contains(id) }, set: { on in if on { typing.insert(id) } else { typing.remove(id) } })
    }

    private var saveBar: some View {
        HStack {
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            Spacer()
            Button("Зберегти і оновити PDF", action: save)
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
            for c in changed { try? model.people.learn(name: c.name, role: c.role) }
            error = nil
            load()
        } catch {
            self.error = "Не вдалося зберегти учасників."
        }
    }
}

/// «Хто це?»: people already recognised in this project (roster + earlier meetings), or a new name.
private struct PersonMenu: View {
    @Binding var choice: SpeakerChoice
    let known: [Person]
    @Binding var typing: Bool

    var body: some View {
        if typing {
            HStack(spacing: 6) {
                TextField("Ім'я нової людини", text: $choice.name).textFieldStyle(.roundedBorder)
                Button { typing = false } label: { Image(systemName: "list.bullet") }
                    .buttonStyle(.borderless).help("Обрати зі списку")
            }
            .frame(minWidth: 200)
        } else {
            Menu {
                ForEach(known) { p in
                    Button(p.role.map { "\(p.name) · \($0)" } ?? p.name) {
                        choice.name = p.name
                        if let role = p.role { choice.role = role }
                    }
                }
                if !known.isEmpty { Divider() }
                Button("+ Нова людина…") {
                    choice.name = ""
                    typing = true
                }
            } label: {
                Text(choice.name.isEmpty ? "Хто це?" : choice.name)
            }
            .frame(minWidth: 200)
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

/// A face that opens a grid of all faces on click; unknown speakers («?») are not clickable.
struct FaceButton: View {
    let face: Face
    /// nil → back to the face from the name.
    let pick: (Int?) -> Void
    @State private var open = false

    var body: some View {
        if let current = face.index {
            Button { open = true } label: { FaceView(face: face, size: 40) }
                .buttonStyle(.plain)
                .help("Змінити обличчя")
                .popover(isPresented: $open, arrowEdge: .bottom) {
                    FacePicker(name: face.name, current: current) { picked in
                        pick(picked)
                        open = false
                    }
                }
        } else {
            FaceView(face: face, size: 40)
        }
    }
}

struct FacePicker: View {
    let name: String
    let current: Int
    let pick: (Int?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Обличчя для «\(name)»").font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(40), spacing: 6), count: 8), spacing: 6) {
                ForEach(0..<Avatars.count, id: \.self) { i in
                    Button { pick(i) } label: {
                        FaceView(face: Face(name: name, index: i), size: 40)
                            .overlay(Circle().stroke(Color.accentColor, lineWidth: i == current ? 3 : 0))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Button("Як з імені") { pick(nil) }
                Spacer()
                Text("Одне обличчя в усіх проєктах").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
    }
}
