import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class PlayerModel: ObservableObject {
    @Published var current: Double = 0
    @Published var duration: Double = 0
    @Published var playing = false
    @Published var rate: Float = 1
    private var player: AVPlayer?
    private var observer: Any?

    func load(_ url: URL?) {
        if let o = observer { player?.removeTimeObserver(o) }
        player?.pause()
        player = nil
        observer = nil
        playing = false
        current = 0
        duration = 0
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        let p = AVPlayer(url: url)
        player = p
        observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.current = t.seconds
                if let d = p.currentItem?.duration.seconds, d.isFinite { self.duration = d }
                self.playing = p.rate != 0
            }
        }
    }

    var available: Bool { player != nil }

    func toggle() {
        guard let p = player else { return }
        if p.rate == 0 { p.playImmediately(atRate: rate) } else { p.pause() }
    }

    func seek(_ t: Double, play: Bool = true) {
        guard let p = player else { return }
        p.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        current = t
        if play { p.playImmediately(atRate: rate) }
    }

    func setRate(_ r: Float) {
        rate = r
        if let p = player, p.rate != 0 { p.rate = r }
    }

    func stop() { player?.pause() }
}

struct SessionDetailView: View {
    let id: UUID
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState
    @StateObject private var player = PlayerModel()
    @State private var title = ""
    @State private var folder = ""
    @State private var follow = true
    @State private var confirmDelete = false
    @State private var copied = false

    private var session: Session? {
        if let s = controller.session, s.id == id { return s }
        return library.session(id)
    }

    var body: some View {
        if let s = session {
            VStack(alignment: .leading, spacing: 0) {
                header(s).padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 12)
                if player.available { playerBar.padding(.horizontal, 24).padding(.bottom, 10) }
                Divider()
                transcript(s)
            }
            .navigationTitle(s.title)
            .onAppear {
                title = s.title
                folder = s.folder
                player.load(s.audioFile.map { library.audioURL($0) })
            }
            .onDisappear { player.stop() }
            .onChange(of: s.status) { _, st in
                if st == .done { player.load(s.audioFile.map { library.audioURL($0) }) }
            }
            .confirmationDialog("Supprimer « \(s.title) » ?", isPresented: $confirmDelete) {
                Button("Supprimer le texte et l'audio", role: .destructive) {
                    player.stop()
                    library.delete(s)
                    state.route = .new
                }
            } message: {
                Text("Cette action est définitive.")
            }
        } else {
            ContentUnavailableView("Transcription introuvable", systemImage: "doc.questionmark")
        }
    }

    private func header(_ s: Session) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Titre", text: $title)
                .textFieldStyle(.plain)
                .font(.system(size: 24, weight: .semibold))
                .onSubmit { commit(s) }
            HStack(spacing: 14) {
                FolderField(folder: $folder)
                    .frame(maxWidth: 280)
                    .onSubmit { commit(s) }
                    .onChange(of: folder) { _, _ in commit(s) }
                Text("\(Fmt.day.string(from: s.created)) · \(Fmt.long(s.duration)) · \(s.wordCount) mots · \(sourceText(s))")
                    .foregroundStyle(.secondary).lineLimit(1)
                if s.status == .running { Text("en cours").foregroundStyle(.orange).font(.callout.weight(.semibold)) }
            }
            HStack(spacing: 8) {
                Button(copied ? "Copié ✓" : "Copier le texte") { copy(s) }
                Menu("Exporter") {
                    Button("Texte (.txt)…") { export(s, srt: false) }
                    Button("Sous-titres (.srt)…") { export(s, srt: true) }
                    if let a = s.audioFile {
                        Button("Afficher l'audio dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.audioURL(a)]) }
                    }
                }
                .fixedSize()
                Spacer()
                Button("Supprimer", role: .destructive) { confirmDelete = true }.disabled(s.status == .running)
            }
        }
    }

    private var playerBar: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 18)
            }
            .buttonStyle(.borderedProminent)
            .clipShape(Circle())
            Text(Fmt.time(player.current)).monospacedDigit().foregroundStyle(.secondary)
            Slider(value: Binding(get: { player.current }, set: { player.seek($0, play: player.playing) }), in: 0...max(1, player.duration))
            Text(Fmt.time(player.duration)).monospacedDigit().foregroundStyle(.secondary)
            Picker("", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                Text("1×").tag(Float(1))
                Text("1,25×").tag(Float(1.25))
                Text("1,5×").tag(Float(1.5))
                Text("2×").tag(Float(2))
            }
            .labelsHidden()
            .frame(width: 80)
            Toggle("Suivre", isOn: $follow).toggleStyle(.checkbox)
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func currentIndex(_ s: Session) -> Int? {
        guard player.available, player.current > 0 else { return nil }
        return s.segments.lastIndex { $0.start <= player.current + 0.2 }
    }

    private func transcript(_ s: Session) -> some View {
        let cur = currentIndex(s)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(s.segments.enumerated()), id: \.element.id) { i, seg in
                        SegmentLine(stamp: Fmt.stamp(seg), text: highlighted(seg.text), current: i == cur)
                            .contentShape(Rectangle())
                            .onTapGesture { if player.available { player.seek(seg.start) } }
                            .id(seg.id)
                    }
                    if s.segments.isEmpty {
                        Text(s.status == .running ? "Le texte apparaîtra ici au fil de la transcription." : "Aucun texte.")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .textSelection(.enabled)
            }
            .onChange(of: cur) { _, new in
                if follow, player.playing, let i = new, i < s.segments.count {
                    withAnimation { proxy.scrollTo(s.segments[i].id, anchor: .center) }
                }
            }
        }
    }

    private func highlighted(_ text: String) -> AttributedString {
        var a = AttributedString(text)
        let q = state.search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return a }
        var searchRange = a.startIndex..<a.endIndex
        while let r = a[searchRange].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            a[r].backgroundColor = Color.orange.opacity(0.35)
            searchRange = r.upperBound..<a.endIndex
        }
        return a
    }

    private func sourceText(_ s: Session) -> String {
        switch s.source {
        case .browser: return s.speed == 0 ? "navigateur, téléchargé" : s.speed > 1 ? "navigateur ×\(String(format: "%g", s.speed))" : "navigateur"
        case .app: return s.sourceName.isEmpty ? "application" : s.sourceName
        case .mic: return "micro"
        case .file: return "fichier"
        }
    }

    private func commit(_ s: Session) {
        var u = s
        u.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? s.title : title
        u.folder = folder.trimmingCharacters(in: .whitespaces)
        guard u.title != s.title || u.folder != s.folder else { return }
        if controller.session?.id == s.id {
            controller.session?.title = u.title
            controller.session?.folder = u.folder
        }
        library.save(u)
    }

    private func copy(_ s: Session) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(s.title)\n\n\(s.plainText)", forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func export(_ s: Session, srt: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = s.title.replacingOccurrences(of: "/", with: "-") + (srt ? ".srt" : ".txt")
        panel.allowedContentTypes = [srt ? UTType(filenameExtension: "srt") ?? .plainText : .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let content: String
        if srt {
            content = s.segments.enumerated().map { i, seg in
                "\(i + 1)\n\(Fmt.srtTime(seg.mediaTime ?? seg.start)) --> \(Fmt.srtTime((seg.mediaTime ?? seg.start) + seg.end - seg.start))\n\(seg.text)\n"
            }.joined(separator: "\n")
        } else {
            content = "\(s.title)\n\(s.folder.isEmpty ? "" : s.folder + " — ")\(Fmt.day.string(from: s.created))\n\n\(s.plainText)\n"
        }
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }
}
