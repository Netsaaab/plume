import AppKit
import WebKit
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
    /// Barre d'espace : lecture / pause (sauf pendant la saisie dans un champ).
    @State private var spaceMonitor: Any?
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
    @State private var searching = false
    /// Passage trouvé affiché (dans la liste des passages qui contiennent le mot cherché).
    @State private var matchIndex = 0
    @State private var showMatches = false
    /// Onglet Mise au propre : le site d'IA ouvert, le cas échéant.
    @State private var aiWeb: AIWebTarget?
    /// Recherche dans la mise en page IA (⌘F dans cet onglet).
    @State private var layoutSearching = false
    /// Le site de l'IA ouvert pour un quiz ou des cartes (onglet Réviser).
    @State private var studyWeb: StudyWebTarget?
    @AppStorage("ai.lastChoice") private var aiChoice = AIStyle.detailed.rawValue
    @AppStorage(Pref.showStamps) private var showStamps = false
    /// Lecture : le texte à la suite, en paragraphes, sans découpage par l'heure des passages.
    @AppStorage("reader.continuous") private var continuous = false
    /// Document importé : ses pages (PDF) plutôt que son texte.
    @AppStorage("doc.pages") private var docPages = false
    @Environment(\.uiScale) private var uiScaleValue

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
        return VStack(spacing: 0) {
            if (tab == 1 && aiWeb == nil) || (tab == 2 && studyWeb == nil) {
                // mise en page IA, réviser : en-tête et contenu défilent ensemble, le contenu s'affiche en entier
                ScrollView {
                    VStack(spacing: 0) {
                        header(s, color: color)
                            .uiMaxWidth(720)
                            .uiPadding(.horizontal, 24)
                            .uiPadding(.top, 22)
                            .frame(maxWidth: .infinity)
                        Group {
                            if tab == 2 {
                                StudyView(scope: .course(s.id), web: $studyWeb).id(s.id)
                            } else {
                                AIWorkArea(session: s, web: $aiWeb, searching: $layoutSearching, pageScroll: true)
                            }
                        }
                        .uiMaxWidth(720)
                        .uiPadding(.horizontal, 24)
                        .uiPadding(.top, 14)
                        .uiPadding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                    }
                }
                .transition(.opacity)
            } else {
            header(s, color: color)
                .uiMaxWidth(720)
                .uiPadding(.horizontal, 24)
                .uiPadding(.top, 22)
                .frame(maxWidth: .infinity)
            Group {
                if tab == 2, let w = studyWeb {
                    // le site de l'IA, pour un quiz ou des cartes
                    AIWebPane(site: w.site, prompt: w.prompt, sessionID: s.id, topInset: 10, onKeep: { text in
                        state.saveStudyWeb(quiz: w.quiz, text: text, sessions: w.sessions, binder: nil, site: w.site,
                                           bothWays: StudyProfiles.active().prefs.bothWays)
                    }) {
                        withAnimation(.easeInOut(duration: 0.25)) { studyWeb = nil }
                    }
                    .background(Color.page)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
                    .uiMaxWidth(720)
                    .uiPadding(.horizontal, 24)
                    .uiPadding(.top, 14)
                    .uiPadding(.bottom, 18)
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                } else if tab == 1 {
                    // la mise en page IA, sous le même en-tête que le texte
                    AIWorkArea(session: s, web: $aiWeb, searching: $layoutSearching)
                        .uiMaxWidth(720)
                        .uiPadding(.horizontal, 24)
                        .uiPadding(.top, 14)
                        // la mise en page descend jusqu'en bas de la fenêtre ; le site de l'IA garde sa marge
                        .uiPadding(.bottom, aiWeb == nil ? 10 : 18)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                } else if s.isDocument, docPages, let pdf = DocFiles.pdfURL(s) {
                    // les pages du PDF, avec les vignettes
                    PDFPagesView(url: pdf)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                        .uiMaxWidth(900)
                        .uiPadding(.horizontal, 24)
                        .uiPadding(.top, 14)
                        .uiPadding(.bottom, 18)
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                } else {
                    transcript(s, color: color)
                        .overlay(alignment: .bottom) {
                            if player.available { floatingPlayer.uiPadding(.bottom, 16) }
                        }
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: tab)
        .onChange(of: state.courseTabRequest) { _, t in
            if let t { tab = t; state.courseTabRequest = nil }
        }
        .task(id: s.id) {
            title = s.title
            if s.isDocument { state.checkDocuments(only: s.id) }
            if let t = state.courseTabRequest { tab = t; state.courseTabRequest = nil }
            if !state.findText.isEmpty {
                find = state.findText
                searching = true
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
        .onAppear {
            spaceMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [player, state] e in
                guard e.keyCode == 49, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
                // une flashcard ouverte : l'espace la retourne
                if let flip = state.spaceAction,
                   !((NSApp.keyWindow?.firstResponder as? NSTextView)?.isEditable ?? false) {
                    flip()
                    return nil
                }
                guard player.available else { return e }
                // on écrit dans un champ (recherche, consigne…) : l'espace reste une espace
                if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable { return e }
                if NSApp.keyWindow?.firstResponder is NSTextField { return e }
                // une page web (site de l'IA, navigateur intégré) : l'espace va à la page (écrire, faire défiler)
                var v = (e.window?.firstResponder ?? NSApp.keyWindow?.firstResponder) as? NSView
                while let cur = v {
                    if cur is WKWebView { return e }
                    v = cur.superview
                }
                // la touche vient d'une autre fenêtre que celle du cours
                if let w = e.window, w.attachedSheet != nil || w.isSheet || w is NSPanel { return e }
                player.toggle()
                return nil
            }
        }
        .onDisappear {
            if let m = spaceMonitor { NSEvent.removeMonitor(m); spaceMonitor = nil }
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

    // MARK: - En-tête : matière, titre, un seul rang d'outils

    private func header(_ s: Session, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2.5).fill(color).uiFrame(width: 9, height: 9)
                Text(crumb(s)).lineLimit(1)
                if let d = s.document {
                    FollowPill(doc: d)
                    if d.follow && d.missing {
                        Text("fichier introuvable").foregroundStyle(.orange)
                        Button("Retrouver…") { state.relocateDocument(s.id) }
                            .buttonStyle(PressStyle()).foregroundStyle(.primary).underline()
                    }
                }
                if loadingAudio {
                    ProgressView().controlSize(.mini)
                    Text("audio…")
                }
            }
            .uiFont(12.5)
            .foregroundStyle(.secondary)
            // un long titre passe à la ligne (sur une seule ligne, il était coupé à mi-hauteur)
            TextField("Titre", text: $title, axis: .vertical)
                .textFieldStyle(.plain)
                .uiFont(27, weight: .bold)
                .lineLimit(1...3)
                .fixedSize(horizontal: false, vertical: true)
                .uiPadding(.top, 6)
                .onSubmit { commitTitle(s) }
            if s.needsFiling, let sug = s.suggestion {
                proposal(s, sug).uiPadding(.top, 12)
            }
            HStack(spacing: 8) {
                // réviser se fait dans l'onglet Réviser du menu, plus dans le cours
                SegTabs(options: [(0, s.isDocument ? "Document" : "Transcription"), (1, "Mise au propre")],
                        selection: $tab)
                if state.rewritingIDs.contains(s.id), let st = state.rewriteStatus {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(st).uiFont(12).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: 8)
                if tab == 1 {
                    // onglet Mise au propre : la consigne, l'IA et le bouton prennent la place des outils du texte
                    AICourseBar(session: s, web: $aiWeb)
                } else if tab == 2 {
                    EmptyView()
                } else if s.isDocument && docPages && DocFiles.pdfURL(s) != nil {
                    EmptyView()
                } else if searching || !find.isEmpty {
                    let found = matches(s)
                    SearchField(prompt: "Chercher dans ce cours", text: $find, autofocus: true)
                        .uiFrame(width: 190)
                        .onSubmit { step(1, found.count) }
                        .onExitCommand { find = ""; searching = false }
                        .onChange(of: find) { _, _ in matchIndex = 0 }
                    if !query.isEmpty {
                        // passage 2 / 7 : les flèches passent d'un passage à l'autre, le nombre ouvre la liste
                        HStack(spacing: 2) {
                            Button { showMatches.toggle() } label: {
                                Text(found.isEmpty ? "0" : "\(min(matchIndex, found.count - 1) + 1) / \(found.count)")
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .uiPadding(.horizontal, 6)
                                    .uiHeight(30)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            .disabled(found.isEmpty)
                            .help("Voir tous les passages")
                            .popover(isPresented: $showMatches, arrowEdge: .bottom) { matchList(s, found) }
                            Button { step(-1, found.count) } label: { Image(systemName: "chevron.up").uiFrame(width: 24, height: 30) }
                                .buttonStyle(PressStyle()).disabled(found.isEmpty).help("Passage précédent (⇧↩)")
                                .keyboardShortcut(.return, modifiers: [.shift])
                            Button { step(1, found.count) } label: { Image(systemName: "chevron.down").uiFrame(width: 24, height: 30) }
                                .buttonStyle(PressStyle()).disabled(found.isEmpty).help("Passage suivant (↩)")
                        }
                        .uiFont(11.5, weight: .semibold)
                    }
                } else {
                    IconTool(symbol: "magnifyingglass", help: "Chercher dans ce cours (⌘F)") { tab = 0; searching = true }
                }
                Button("") { findShortcut() }.keyboardShortcut("f").hidden().uiFrame(width: 0)
                Button("") { findShortcut() }.keyboardShortcut("f", modifiers: .control).hidden().uiFrame(width: 0)
                if tab == 0, s.isDocument {
                    if s.document?.isPDF == true, DocFiles.pdfURL(s) != nil {
                        SegTabs(options: [(0, "Texte"), (1, "Pages")],
                                selection: Binding(get: { docPages ? 1 : 0 }, set: { docPages = $0 == 1 }))
                    }
                    if (s.document.map { DocFiles.locate($0) != nil } ?? false) || DocFiles.pdfURL(s) != nil {
                        Button("Ouvrir le fichier") { s.openOriginal() }.buttonStyle(OutlineButton(compact: true))
                    }
                    DocumentMenu(session: s, confirmDelete: $confirmDelete, copied: $copied)
                } else if tab == 0 { moreMenu(s) }
            }
            .uiPadding(.top, 16)
            .uiPadding(.bottom, 12)
            Rectangle().fill(Color.line).uiHeight(1)
        }
    }

    /// ⌘F : chercher dans la mise en page IA si on y est (et qu'elle est affichée), sinon dans le texte.
    private func findShortcut() {
        if tab == 1 && aiWeb == nil {
            layoutSearching = true
        } else {
            tab = 0; searching = true
        }
    }

    private func crumb(_ s: Session) -> String {
        let path = library.path(of: s.subjectID) ?? "À ranger"
        if let d = s.document { return [path, d.summary].joined(separator: " · ") }
        return ([path, Fmt.dayShort.string(from: s.when), Fmt.long(s.duration)]).joined(separator: " · ")
    }

    /// Tout le reste : copier, exporter, ranger, type, affichage, supprimer.
    private func moreMenu(_ s: Session) -> some View {
        Menu {
            Button(copied ? "Copié ✓" : "Copier le texte") { copy(s) }
            Menu("Exporter") {
                Button("Texte (.txt)…") { export(s, srt: false) }
                Button("Sous-titres (.srt)…") { export(s, srt: true) }
                if let a = s.audioFile {
                    Button("Afficher l'audio dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.audioURL(a)]) }
                }
            }
            if let dir = library.folderURL(of: s.id) {
                Button("Ouvrir le dossier du cours") { NSWorkspace.shared.open(dir) }
            }
            Menu("Ranger dans") {
                FolderMenuItems { state.move(s.id, to: $0) }
                Divider()
                Button("Nouvelle matière…") { state.newSubject(for: s.id) }
                Button("À ranger") { state.move(s.id, to: nil) }
            }
            Divider()
            Toggle("Texte à la suite (sans découpage)", isOn: $continuous)
            Toggle("Afficher l'heure des passages", isOn: $showStamps).disabled(continuous)
            if player.available { Toggle("Suivre la lecture", isOn: $follow) }
            Divider()
            Button("Supprimer le cours…", role: .destructive) { confirmDelete = true }
        } label: {
            // tout le carré est cliquable (avant, seuls les trois points l'étaient)
            Image(systemName: "ellipsis")
                .uiFont(13)
                .uiFrame(width: 28, height: 28)
                .hoverFill(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Copier, exporter, ranger, type, supprimer…")
    }

    // MARK: - Lecteur flottant

    private var floatingPlayer: some View {
        HStack(spacing: 12) {
            Button { player.toggle() } label: {
                Image(systemName: player.playing ? "pause.fill" : "play.fill")
                    .uiFont(13)
                    .foregroundStyle(Color.page)
                    .uiFrame(width: 34, height: 34)
                    .background(Color.primary, in: Circle())
            }
            .buttonStyle(PressStyle())
            .keyboardShortcut(.space, modifiers: [.option])
            Button { player.seek(player.current - 15, play: player.playing) } label: { Image(systemName: "gobackward.15") }
                .buttonStyle(PressStyle()).help("Reculer de 15 s")
            Button { player.seek(player.current + 15, play: player.playing) } label: { Image(systemName: "goforward.15") }
                .buttonStyle(PressStyle()).help("Avancer de 15 s")
            Text(Fmt.time(player.current)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            Slider(value: Binding(get: { player.current }, set: { player.seek($0, play: player.playing) }),
                   in: 0...max(1, player.duration))
                .controlSize(.small)
            Text(Fmt.time(player.duration)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            Menu {
                ForEach([Float(1), 1.25, 1.5, 1.75, 2], id: \.self) { r in
                    Button(String(format: "%g×", r).replacingOccurrences(of: ".", with: ",")) { player.setRate(r) }
                }
            } label: {
                Text(String(format: "%g×", player.rate).replacingOccurrences(of: ".", with: ","))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .uiPadding(.horizontal, 8)
            .uiHeight(24)
            .background(Color.soft, in: RoundedRectangle(cornerRadius: 6))
        }
        .uiFont(13)
        .uiPadding(.leading, 8)
        .uiPadding(.trailing, 14)
        .uiPadding(.vertical, 7)
        .uiMaxWidth(580)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.line))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 6)
        .uiPadding(.horizontal, 24)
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
        .uiPadding(12)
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
        let matches = self.matches(s)
        let currentMatch = matches.isEmpty ? nil : matches[min(matchIndex, matches.count - 1)]
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !q.isEmpty {
                        Text(matches.isEmpty ? "« \(q) » n'apparaît pas dans ce cours." : "« \(q) » : \(occurrences(s, q)) fois, dans \(matches.count) passage\(matches.count > 1 ? "s" : ""). ↩ pour passer au suivant.")
                            .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.bottom, 6)
                    }
                    if s.isDocument {
                        documentText(s, q: q, currentMatch: currentMatch)
                    } else if continuous {
                        continuousText(s, cur: cur, q: q, currentMatch: currentMatch, color: color)
                    } else {
                    ForEach(Array(s.segments.enumerated()), id: \.element.id) { i, seg in
                        if q.isEmpty, startsBlock(s, i) {
                            Text(blockLabel(seg.start))
                                .uiFont(11, weight: .bold)
                                .tracking(1)
                                .foregroundStyle(.tertiary)
                                .padding(.top, i == 0 ? 2 : 14)
                                .uiPadding(.bottom, 2)
                                .uiPadding(.horizontal, 10)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            if showStamps {
                                Text(Fmt.stamp(seg))
                                    .font(.system(size: 11.5).monospacedDigit())
                                    .foregroundStyle(i == cur ? color : .secondary)
                                    .frame(width: 58, alignment: .leading)
                            }
                            Text(highlighted(seg.text, q))
                                .uiFont(TextSize.body(textSize) + 0.5)
                                .lineSpacing(6)
                                .foregroundStyle(Color.primary.opacity(0.9))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .uiPadding(.vertical, 6)
                        .uiPadding(.horizontal, 10)
                        .background(seg.id == currentMatch ? Color.yellow.opacity(0.16) : (i == cur ? color.opacity(0.11) : Color.clear),
                                    in: RoundedRectangle(cornerRadius: 8))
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
                    }
                    if s.segments.isEmpty {
                        Text("Aucun texte.").foregroundStyle(.secondary)
                    }
                }
                // les deux affichages partagent les mêmes identifiants de passage : on reconstruit la liste
                // quand on change, sinon l'ancien affichage reste en place jusqu'au changement de page
                .id(continuous ? "suite" : "heures")
                .uiMaxWidth(740)
                .uiPadding(.horizontal, 14)
                .uiPadding(.top, 16)
                .padding(.bottom, player.available ? 90 : 28)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
            }
            .onChange(of: cur) { _, new in
                if follow, player.playing, let i = new, i < s.segments.count {
                    withAnimation { proxy.scrollTo(scrollID(s, s.segments[i].id), anchor: .center) }
                }
            }
            .onChange(of: currentMatch) { _, m in
                if let m { withAnimation { proxy.scrollTo(scrollID(s, m), anchor: .center) } }
            }
        }
    }

    // MARK: - Recherche dans le cours

    private var query: String { find.trimmingCharacters(in: .whitespaces) }

    /// Les passages qui contiennent le mot cherché, dans l'ordre du cours.
    private func matches(_ s: Session) -> [UUID] {
        let q = Words.norm(query)
        guard !q.isEmpty else { return [] }
        return s.segments.filter { Words.norm($0.text).contains(q) }.map(\.id)
    }

    /// Nombre total d'apparitions du mot (plusieurs par passage possibles).
    private func occurrences(_ s: Session, _ q: String) -> Int {
        let n = Words.norm(q)
        guard !n.isEmpty else { return 0 }
        return s.segments.reduce(0) { $0 + Words.norm($1.text).components(separatedBy: n).count - 1 }
    }

    private func step(_ d: Int, _ count: Int) {
        guard count > 0 else { return }
        tab = 0
        matchIndex = ((min(matchIndex, count - 1) + d) % count + count) % count
    }

    /// La liste des passages trouvés : l'heure et un extrait ; un clic y va.
    private func matchList(_ s: Session, _ ids: [UUID]) -> some View {
        let q = query
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { k, id in
                    if let seg = s.segments.first(where: { $0.id == id }) {
                        Button {
                            matchIndex = k
                            showMatches = false
                            tab = 0
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(Fmt.stamp(seg)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary)
                                    .frame(width: 52, alignment: .leading)
                                Text(highlighted(excerpt(seg.text, q), q)).uiFont(12.5).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .uiPadding(.vertical, 7)
                            .uiPadding(.horizontal, 10)
                            .background(k == matchIndex ? Color.soft : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
            .uiPadding(6)
        }
        .frame(width: 380, height: min(360, CGFloat(ids.count) * 52 + 12))
    }

    /// Un extrait centré sur le mot trouvé.
    private func excerpt(_ text: String, _ q: String) -> String {
        guard let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return text }
        let start = text.index(r.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(r.upperBound, offsetBy: 90, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }

    // MARK: - Document importé : titres et paragraphes

    @ViewBuilder private func documentText(_ s: Session, q: String, currentMatch: UUID?) -> some View {
        let body = TextSize.body(textSize)
        ForEach(Array(s.segments.enumerated()), id: \.element.id) { i, seg in
            let level = s.docLevel(i)
            Text(highlighted(seg.text, q))
                .font(.system(size: (level == 1 ? body + 6 : level == 2 ? body + 3 : level == 3 ? body + 1 : body + 0.5) * uiScaleValue,
                              weight: level == 0 ? .regular : .bold, design: .serif))
                .lineSpacing(level == 0 ? 6 : 2)
                .foregroundStyle(Color.primary.opacity(level == 0 ? 0.9 : 1))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, level == 1 && i > 0 ? 16 * uiScaleValue : (level > 0 && i > 0 ? 8 * uiScaleValue : 0))
                .uiPadding(.vertical, 4)
                .uiPadding(.horizontal, 10)
                .background(seg.id == currentMatch ? Color.yellow.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .contextMenu {
                    Button("Copier ce passage") { CourseExport.copyText(seg.text) }
                    Button("Copier tout le texte") { CourseExport.copyText(s.documentMarkdown) }
                }
                .id(seg.id)
        }
    }

    // MARK: - Texte à la suite

    /// Les passages regroupés en paragraphes : on coupe sur un long silence ou quand le paragraphe devient long.
    private func paragraphs(_ s: Session) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var start = 0, chars = 0
        for i in s.segments.indices {
            if i > start {
                let gap = s.segments[i].start - s.segments[i - 1].end
                if gap > 3 || chars > 700 {
                    out.append(start..<i)
                    start = i; chars = 0
                }
            }
            chars += s.segments[i].text.count
        }
        if start < s.segments.count { out.append(start..<s.segments.count) }
        return out
    }

    /// En texte à la suite, on fait défiler jusqu'au paragraphe qui contient le passage.
    private func scrollID(_ s: Session, _ seg: UUID) -> UUID {
        guard continuous, let i = s.segments.firstIndex(where: { $0.id == seg }) else { return seg }
        return paragraphs(s).first { $0.contains(i) }.map { s.segments[$0.lowerBound].id } ?? seg
    }

    @ViewBuilder private func continuousText(_ s: Session, cur: Int?, q: String, currentMatch: UUID?, color: Color) -> some View {
        ForEach(paragraphs(s), id: \.lowerBound) { r in
            let first = s.segments[r.lowerBound]
            let isCur = cur.map { r.contains($0) } ?? false
            let hasMatch = currentMatch.map { m in s.segments[r].contains { $0.id == m } } ?? false
            Text(highlighted(s.segments[r].map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " "), q))
                .uiFont(TextSize.body(textSize) + 0.5)
                .lineSpacing(6)
                .foregroundStyle(Color.primary.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .uiPadding(.vertical, 7)
                .uiPadding(.horizontal, 10)
                .background(hasMatch ? Color.yellow.opacity(0.16) : (isCur ? color.opacity(0.08) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onTapGesture { if player.available { player.seek(first.start) } }
                .contextMenu {
                    if player.available { Button("Écouter à partir d'ici") { player.seek(first.start) } }
                    Button("Copier ce paragraphe") { CourseExport.copyText(s.segments[r].map(\.text).joined(separator: " ")) }
                    Button("Copier tout le texte") {
                        CourseExport.copyText(paragraphs(s).map { p in s.segments[p].map(\.text).joined(separator: " ") }.joined(separator: "\n\n"))
                    }
                }
                .id(first.id)
        }
    }

    /// Un repère toutes les 5 minutes, à la place de l'heure de chaque passage.
    private func startsBlock(_ s: Session, _ i: Int) -> Bool {
        guard i > 0 else { return true }
        return Int(s.segments[i].start / 300) != Int(s.segments[i - 1].start / 300)
    }

    private func blockLabel(_ t: Double) -> String {
        let m = Int(t / 300) * 5
        if m == 0 { return "DÉBUT" }
        return m < 60 ? "\(m) MIN" : String(format: "%d H %02d", m / 60, m % 60)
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

/// Onglets de la page d'un cours (Texte · Mise en page).
struct SegTabs: View {
    let options: [(Int, String)]
    @Binding var selection: Int
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { o in
                Button { selection = o.0 } label: {
                    Text(o.1)
                        .uiFont(12.5, weight: selection == o.0 ? .semibold : .medium)
                        .foregroundStyle(selection == o.0 ? Color.primary : Color.secondary)
                        .uiPadding(.horizontal, 12)
                        .uiHeight(22)
                        .background {
                            if selection == o.0 {
                                RoundedRectangle(cornerRadius: 7).fill(Color.page)
                                    .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "onglet", in: space)
                            }
                        }
                        .hoverFill(RoundedRectangle(cornerRadius: 7), selection == o.0 ? 0 : 0.06)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .uiPadding(3)
        .background(Color.soft, in: RoundedRectangle(cornerRadius: 9))
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: selection)
    }
}

/// Petit bouton carré avec une icône.
struct IconTool: View {
    let symbol: String
    var help: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .uiFont(13)
                .uiFrame(width: 28, height: 28)
                .hoverFill(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}
