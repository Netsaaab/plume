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

struct CourseView: View {
    let id: UUID
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var state: AppState
    @StateObject private var player = PlayerModel()
    @AppStorage(Pref.textSize) private var textSize = 1
    @State private var title = ""
    @State private var follow = true
    @State private var confirmDelete = false
    @State private var copied = false
    @State private var find = ""
    @State private var loadingAudio = false
    @State private var savedPosition: Double = 0
    @State private var propChoice = "none"
    @State private var propKind = ""
    @State private var tab = 0

    private var session: Session? {
        if let s = controller.session, s.id == id, s.status == .running { return s }
        return library.session(id)
    }

    var body: some View {
        if let s = session {
            if s.status == .running {
                LiveView()
            } else {
                content(s)
            }
        } else {
            ContentUnavailableView("Cours introuvable", systemImage: "doc.questionmark")
        }
    }

    private func content(_ s: Session) -> some View {
        let subj = library.root(of: s.subjectID)
        let color = subj?.color ?? Color(hex: "#57534e")
        let ink = subj?.onColor ?? .white
        return VStack(spacing: 0) {
            band(s, subj: subj, color: color, ink: ink)
            actions(s)
                .uiMaxWidth(820)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            if s.needsFiling, let sug = s.suggestion {
                proposal(s, sug)
                    .uiMaxWidth(820)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 8)
            }
            HStack {
                PillPicker(options: [(0, "Transcription"),
                                     (1, "Mise en page\(s.rewrites.isEmpty ? "" : " (\(s.rewrites.count))")"),
                                     (2, "Réviser\(s.study.isEmpty ? "" : " (\(s.study.count))")")], selection: $tab)
                Spacer()
            }
            .uiMaxWidth(820)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            Divider()
            if tab == 1 {
                RewritePanel(session: s)
            } else if tab == 2 {
                StudyPanel(session: s)
            } else {
                transcript(s, color: color)
            }
        }
        .onChange(of: s.rewrites.count) { old, new in if new > old { tab = 1 } }
        .onChange(of: s.study.count) { old, new in if new > old { tab = 2 } }
        .onChange(of: state.rewritingIDs.contains(s.id)) { _, on in if on && tab == 0 { tab = 1 } }
        .task(id: s.id) {
            title = s.title
            if Demo.page == "rewrite" { tab = 1 }
            if Demo.page == "cards" || Demo.page == "quiz" { tab = 2 }
            if !state.findText.isEmpty {
                find = state.findText
                state.findText = ""
            }
            savedPosition = s.lastPosition
            if let a = s.audioFile {
                loadingAudio = true
                let url = await library.localAudio(a)
                player.load(url)
                loadingAudio = false
                if s.lastPosition > 5, s.lastPosition < s.duration - 5 { player.seek(s.lastPosition, play: false) }
            }
        }
        .onChange(of: player.current) { _, t in
            if abs(t - savedPosition) > 15 { savePosition(t) }
        }
        .onDisappear {
            if player.current > 0 { savePosition(player.current) }
            player.stop()
        }
        .confirmationDialog("Supprimer « \(s.title) » ?", isPresented: $confirmDelete) {
            Button("Supprimer le texte et l'audio", role: .destructive) {
                player.stop()
                library.delete(s)
                state.back()
            }
        } message: {
            Text("Cette action est définitive.")
        }
    }

    // MARK: - Bandeau (titre + lecteur)

    private func band(_ s: Session, subj: Subject?, color: Color, ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(library.path(of: s.subjectID) ?? "À ranger")\(s.kind.flatMap { k in library.subject(s.subjectID).map { Kinds.matches(folder: $0.name, kind: k) } == true ? nil : " · \(k)" } ?? "") · \(Fmt.dayLong.string(from: s.when)) · \(Fmt.long(s.duration))")
                .uiFont(12.5, weight: .semibold)
                .foregroundStyle(ink.opacity(0.8))
            TextField("Titre", text: $title)
                .textFieldStyle(.plain)
                .uiFont(28, weight: .bold)
                .foregroundStyle(ink)
                .onSubmit { commitTitle(s) }
            if player.available {
                HStack(spacing: 12) {
                    Button { player.toggle() } label: {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .uiFont(15)
                            .foregroundStyle(color)
                            .frame(width: 42, height: 42)
                            .background(ink, in: Circle())
                    }
                    .buttonStyle(.plain)
                    Text(Fmt.time(player.current)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(ink)
                    Slider(value: Binding(get: { player.current }, set: { player.seek($0, play: player.playing) }),
                           in: 0...max(1, player.duration))
                        .tint(ink)
                    Text(Fmt.time(player.duration)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(ink.opacity(0.8))
                    Menu {
                        ForEach([Float(1), 1.25, 1.5, 1.75, 2], id: \.self) { r in
                            Button(String(format: "%g×", r).replacingOccurrences(of: ".", with: ",")) { player.setRate(r) }
                        }
                    } label: {
                        Text(String(format: "%g×", player.rate).replacingOccurrences(of: ".", with: ","))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .overlay(Capsule().stroke(ink.opacity(0.5)))
                }
                .padding(.top, 4)
            } else if loadingAudio {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Récupération de l'audio…").uiFont(12.5).foregroundStyle(ink.opacity(0.85))
                }
            } else {
                Text("Pas d'audio enregistré pour ce cours.").uiFont(12.5).foregroundStyle(ink.opacity(0.8))
            }
        }
        .uiMaxWidth(820, alignment: .leading)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
        .background(color)
    }

    // MARK: - Actions

    private func actions(_ s: Session) -> some View {
        HStack(spacing: 8) {
            Button(copied ? "Copié ✓" : "Copier le texte") { copy(s) }.buttonStyle(OutlineButton(compact: true))
            Menu("Exporter") {
                Button("Texte (.txt)…") { export(s, srt: false) }
                Button("Sous-titres (.srt)…") { export(s, srt: true) }
                if let a = s.audioFile {
                    Button("Afficher l'audio dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.audioURL(a)]) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            Menu("Ranger dans") {
                FolderMenuItems { state.move(s.id, to: $0) }
                Divider()
                Button("Nouvelle matière…") { state.newSubject(for: s.id) }
                Button("À ranger") { state.move(s.id, to: nil) }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            Menu(s.kind ?? "Type") {
                ForEach(Kinds.all, id: \.self) { k in Button(k) { state.setKind(s.id, k) } }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .padding(.horizontal, 10).frame(height: 28)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
            RewriteButton(ids: [s.id], label: s.title)
            if player.available {
                Toggle("Suivre la lecture", isOn: $follow).toggleStyle(.checkbox).uiFont(12.5)
            }
            Spacer()
            SearchField(prompt: "Chercher dans ce cours", text: $find).frame(width: 190)
            Button { confirmDelete = true } label: { Image(systemName: "trash") }
                .buttonStyle(OutlineButton(compact: true))
                .foregroundStyle(.red)
                .help("Supprimer")
        }
    }

    private func proposal(_ s: Session, _ sug: Suggestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(.secondary)
                Text("Où ranger ce cours ?").uiFont(13, weight: .semibold)
                Text("Nom proposé : \(sug.title)").uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                SubjectMenu(choice: $propChoice, proposedNew: sug.newSubjectName)
                KindPicker(kind: $propKind)
                Spacer()
                Button("Ranger") {
                    let (sid, newName) = SubjectMenu.parse(propChoice)
                    state.file(s.id, title: title.isEmpty ? s.title : title, subjectID: sid, newSubjectName: newName,
                               kind: propKind.isEmpty ? sug.kind : propKind, suggestion: sug)
                }
                .buttonStyle(PrimaryButton())
                .disabled(propChoice == "none")
            }
        }
        .padding(12)
        .background(Color.softer, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
        .onAppear {
            propKind = sug.kind
            propChoice = state.proposedFolder(sug).map { "id:\($0.uuidString)" } ?? sug.newSubjectName.map { "new:\($0)" } ?? "none"
        }
    }

    // MARK: - Texte

    private func currentIndex(_ s: Session) -> Int? {
        guard player.available, player.current > 0 else { return nil }
        return s.segments.lastIndex { $0.start <= player.current + 0.2 }
    }

    private func transcript(_ s: Session, color: Color) -> some View {
        let cur = currentIndex(s)
        let q = find.trimmingCharacters(in: .whitespaces)
        let matches = q.isEmpty ? [] : s.segments.filter { Words.norm($0.text).contains(Words.norm(q)) }.map(\.id)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !q.isEmpty {
                        Text(matches.isEmpty ? "« \(q) » n'apparaît pas dans ce cours." : "\(matches.count) passage\(matches.count > 1 ? "s" : "") avec « \(q) »")
                            .uiFont(12.5).foregroundStyle(.secondary).padding(.bottom, 6)
                    }
                    ForEach(Array(s.segments.enumerated()), id: \.element.id) { i, seg in
                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(Fmt.stamp(seg))
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(i == cur ? color : .secondary)
                                .fontWeight(i == cur ? .semibold : .regular)
                                .frame(width: 66, alignment: .leading)
                            Text(highlighted(seg.text, q))
                                .uiFont(TextSize.body(textSize))
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .background(i == cur ? color.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                        .onTapGesture { if player.available { player.seek(seg.start) } }
                        .contextMenu {
                            if player.available {
                                Button("Écouter à partir d'ici") { player.seek(seg.start) }
                            }
                            Button("Copier ce passage") { CourseExport.copyText(seg.text) }
                            Button("Copier avec l'horodatage") { CourseExport.copyText("[\(Fmt.stamp(seg))] \(seg.text)") }
                            Button("Copier d'ici à la fin") {
                                CourseExport.copyText(s.segments[i...].map { "[\(Fmt.stamp($0))] \($0.text)" }.joined(separator: "\n\n"))
                            }
                            Divider()
                            Button("Chercher ce passage dans tous mes cours") {
                                let words = seg.text.split(separator: " ").prefix(4).joined(separator: " ")
                                state.findText = words
                                state.go(.courses)
                            }
                        }
                        .id(seg.id)
                    }
                    if s.segments.isEmpty {
                        Text("Aucun texte.").foregroundStyle(.secondary)
                    }
                }
                .uiMaxWidth(820)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .onChange(of: cur) { _, new in
                if follow, player.playing, let i = new, i < s.segments.count {
                    withAnimation { proxy.scrollTo(s.segments[i].id, anchor: .center) }
                }
            }
            .onChange(of: matches.first) { _, first in
                if let first { withAnimation { proxy.scrollTo(first, anchor: .center) } }
            }
        }
    }

    private func highlighted(_ text: String, _ q: String) -> AttributedString {
        var a = AttributedString(text)
        guard !q.isEmpty else { return a }
        var searchRange = a.startIndex..<a.endIndex
        while let r = a[searchRange].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            a[r].backgroundColor = Color.yellow.opacity(0.45)
            searchRange = r.upperBound..<a.endIndex
        }
        return a
    }

    // MARK: - Enregistrer

    private func savePosition(_ t: Double) {
        savedPosition = t
        guard var s = library.session(id) else { return }
        s.lastPosition = t
        library.save(s, soon: true)
    }

    private func commitTitle(_ s: Session) {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, var cur = library.session(s.id), cur.title != t else { return }
        cur.title = t
        library.save(cur)
    }

    private func copy(_ s: Session) {
        CourseExport.copy(s)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func export(_ s: Session, srt: Bool) {
        CourseExport.export(s, srt: srt, folderPath: library.path(of: s.subjectID))
    }
}

/// Copier et exporter un cours (page du cours, clics droits).
enum CourseExport {
    static func copy(_ s: Session) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(s.title)\n\n\(s.plainText)", forType: .string)
    }

    static func copyText(_ t: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(t, forType: .string)
    }

    @MainActor static func export(_ s: Session, srt: Bool, folderPath: String?) {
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
            content = "\(s.title)\n\(folderPath.map { $0 + " — " } ?? "")\(Fmt.day.string(from: s.when))\n\n\(s.plainText)\n"
        }
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }
}
