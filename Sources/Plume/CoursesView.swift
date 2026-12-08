import SwiftUI

struct CoursesView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(Pref.sort) private var sort = "recent"
    @AppStorage("collapsedSubjects") private var collapsedRaw = ""
    @State private var search = ""
    @State private var toDelete: Subject?
    @State private var kindForm: KindFormMode?
    @State private var archiving = false

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    private func toggle(_ id: UUID) {
        var c = collapsed
        if c.contains(id.uuidString) { c.remove(id.uuidString) } else { c.insert(id.uuidString) }
        collapsedRaw = c.joined(separator: ",")
    }

    private var visibleSubjects: [Subject] { library.roots }

    private var toFile: [Session] {
        library.sessions.filter { s in
            s.status == .done && (s.needsFiling || s.analyzing || library.subject(s.subjectID) == nil)
        }
        .sorted { $0.created > $1.created }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("Mes cours").uiFont(26, weight: .bold)
                    Spacer()
                    SearchField(prompt: "Rechercher un mot", text: $search).uiFrame(width: 220)
                    Menu {
                        Picker("Trier", selection: $sort) {
                            Text("Plus récents").tag("recent")
                            Text("Plus anciens").tag("oldest")
                            Text("Titre (A → Z)").tag("title")
                            Text("Plus longs").tag("longest")
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text("Trier")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .uiPadding(.horizontal, 12)
                    .uiHeight(30)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                    Menu {
                        Button("Nouvelle matière…") { state.newSubject() }
                        Menu("Nouveau dossier dans") {
                            FolderMenuItems { state.newSubject(parent: $0) }
                        }
                        Divider()
                        Button("Nouveau type de séance…") { kindForm = .new }
                        if !library.roots.isEmpty {
                            Button("Sous-dossiers par type dans les matières…") { kindForm = .folders }
                        }
                        if schedule.isConfigured {
                            Divider()
                            Button("Créer les matières depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                        }
                        Divider()
                        if !library.archiveLabels.isEmpty {
                            Menu("Années archivées") {
                                ForEach(library.archiveLabels, id: \.self) { y in Button("Année \(y)") { state.go(.archive(y)) } }
                            }
                        }
                        Button("Archiver l'année…") { archiving = true }
                    } label: {
                        Text("+ Nouveau")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .uiPadding(.horizontal, 12)
                    .uiHeight(30)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                }
                if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResults(query: search)
                } else {
                    if !toFile.isEmpty { toFileBox }
                    ForEach(visibleSubjects) { subj in
                        FolderSection(folder: subj, depth: 0, sort: sort, collapsed: collapsed,
                                      onToggle: { toggle($0) }, onDelete: { toDelete = $0 })
                    }
                    if library.sessions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aucun cours pour l'instant.").uiFont(15, weight: .semibold)
                            Text("Dépose un enregistrement sur l'accueil, colle un lien ou écoute une application : le cours sera transcrit puis rangé ici.")
                                .foregroundStyle(.secondary)
                            Button("Transcrire un cours") { state.home() }.buttonStyle(PrimaryButton()).uiPadding(.top, 6)
                        }
                        .uiPadding(.top, 20)
                    } else if library.roots.isEmpty {
                        HStack {
                            Text("Crée tes matières (« + Matière ») : chaque cours y sera rangé, avec sa couleur.")
                                .foregroundStyle(.secondary)
                            if schedule.isConfigured {
                                Button("Les créer depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                                    .buttonStyle(OutlineButton(compact: true))
                            }
                        }
                        .uiPadding(.top, 8)
                    }
                }
            }
            .uiMaxWidth(880)
            .frame(maxWidth: .infinity)
            .uiPadding(.horizontal, 24)
            .uiPadding(.top, 6)
            .uiPadding(.bottom, 30)
            .frame(maxWidth: .infinity, minHeight: 500, alignment: .top)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Nouvelle matière…") { state.newSubject() }
                if schedule.isConfigured {
                    Button("Créer les matières depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                }
                Divider()
                Button("Tout déplier") { collapsedRaw = "" }
                Button("Tout replier") { collapsedRaw = library.subjects.map(\.id.uuidString).joined(separator: ",") }
                Menu("Trier") {
                    Button((sort == "recent" ? "✓ " : "") + "Plus récents") { sort = "recent" }
                    Button((sort == "oldest" ? "✓ " : "") + "Plus anciens") { sort = "oldest" }
                    Button((sort == "title" ? "✓ " : "") + "Titre (A → Z)") { sort = "title" }
                    Button((sort == "longest" ? "✓ " : "") + "Plus longs") { sort = "longest" }
                }
            }
        }
        .onAppear {
            if !state.findText.isEmpty {
                search = state.findText
                state.findText = ""
            }
        }
        .onAppear { if Demo.page == "kinds" { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { kindForm = .folders } } }
        .sheet(isPresented: $archiving) { ArchiveYearSheet().environmentObject(library).environmentObject(state) }
        .sheet(item: $kindForm) { mode in
            KindForm(existing: mode == .folders) { _ in kindForm = nil }
                .environmentObject(library).environmentObject(state)
        }
        .confirmationDialog("Supprimer « \(toDelete?.name ?? "") » ?",
                            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            presenting: toDelete) { s in
            Button("Supprimer le dossier", role: .destructive) { library.deleteSubject(s) }
        } message: { s in
            Text(s.isRoot ? "Ses sous-dossiers sont supprimés. Les cours ne sont pas supprimés : ils passent dans « À ranger »."
                 : "Ses sous-dossiers sont supprimés. Les cours ne sont pas supprimés : ils remontent dans le dossier parent.")
        }
    }

    private var toFileBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("À ranger · \(toFile.count)").uiFont(13.5, weight: .semibold)
            ForEach(toFile.prefix(8)) { s in ToFileRow(session: s) }
            if toFile.count > 8 {
                Text("et \(toFile.count - 8) autres…").uiFont(12.5).foregroundStyle(.secondary)
            }
        }
        .uiPadding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
    }
}

/// Un cours à ranger, avec la proposition de l'analyse.
struct ToFileRow: View {
    let session: Session
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var confirmDelete = false

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if session.analyzing {
                    Text("« \(session.title) » : analyse en cours…")
                } else if let sug = session.suggestion {
                    Text("« \(session.title) » : nom proposé ") + Text(sug.title).bold()
                } else {
                    Text("« \(session.title) »")
                }
            }
            .uiFont(13.5)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { state.go(.course(session.id)) }
            if let sug = session.suggestion, !session.analyzing {
                let target = state.proposedFolder(sug).flatMap { library.path(of: $0) } ?? sug.newSubjectName
                Button(target.map { "Ranger dans \($0)" } ?? "Accepter le nom") { state.accept(session) }
                    .buttonStyle(PrimaryButton())
            } else if !session.analyzing {
                Button("Analyser") { state.analyze(session, force: true) }.buttonStyle(OutlineButton(compact: true))
            }
            Menu {
                FolderMenuItems { state.move(session.id, to: $0) }
                Divider()
                Button("Nouvelle matière…") { state.newSubject(for: session.id) }
            } label: {
                Text("Choisir…")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .uiPadding(.horizontal, 10)
            .uiHeight(30)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
        }
        .contentShape(Rectangle())
        .contextMenu {
            if session.suggestion != nil { Button("Accepter la proposition") { state.accept(session) } }
            Menu("Ranger dans") { FolderMenuItems { state.move(session.id, to: $0) } }
            Button("Analyser à nouveau") { state.analyze(session, force: true) }
            Button("Ouvrir") { state.go(.course(session.id)) }
            Divider()
            Button("Supprimer…", role: .destructive) { confirmDelete = true }
        }
        .confirmationDialog("Supprimer « \(session.title) » ?", isPresented: $confirmDelete) {
            Button("Supprimer le texte et l'audio", role: .destructive) { library.delete(session) }
        } message: { Text("Cette action est définitive.") }
    }
}

/// Un dossier de l'arborescence : ses sous-dossiers puis ses cours. Accepte les cours et dossiers glissés.
struct FolderSection: View {
    let folder: Subject
    let depth: Int
    let sort: String
    let collapsed: Set<String>
    var onToggle: (UUID) -> Void
    var onDelete: (Subject) -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var dropTarget = false

    private var isCollapsed: Bool { collapsed.contains(folder.id.uuidString) }

    private var ownSessions: [Session] {
        let list = library.sessions.filter { $0.subjectID == folder.id && !$0.needsFiling }
        switch sort {
        case "oldest": return list.sorted { $0.when < $1.when }
        case "title": return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "longest": return list.sorted { $0.duration > $1.duration }
        default: return list.sorted { $0.when > $1.when }
        }
    }

    var body: some View {
        let kids = library.children(of: folder.id)
        let ids = Set([folder.id] + library.descendants(of: folder.id).map(\.id))
        let all = library.sessions.filter { $0.subjectID.map(ids.contains) == true && !$0.needsFiling }
        let color = Color(hex: library.color(of: folder.id) ?? folder.colorHex)
        let own = ownSessions
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Button { onToggle(folder.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .uiFont(10, weight: .bold).uiFrame(width: 12)
                        if folder.isRoot {
                            // la couleur de la matière : un petit trait devant son nom
                            RoundedRectangle(cornerRadius: 1.5).fill(color).uiFrame(width: 3, height: 16)
                        }
                        Text(folder.name)
                            .uiFont(folder.isRoot ? 14.5 : 13, weight: folder.isRoot ? .semibold : .medium)
                            .foregroundStyle(folder.isRoot ? Color.primary : Color.secondary)
                        Text("\(all.count) cours · \(Fmt.long(all.reduce(0) { $0 + $1.duration }))")
                            .uiFont(12.5).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                Spacer()
                Menu {
                    FolderContextMenu(folder: folder, onDelete: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.vertical, folder.isRoot ? 8 : 5)
            .uiPadding(.horizontal, 6)
            .padding(.leading, CGFloat(depth) * 22)
            .background(dropTarget ? color.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .contextMenu { FolderContextMenu(folder: folder, onDelete: onDelete) }
            .draggable("f:" + folder.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                for i in items { DropPayload.handle(i, into: folder.id, state: state, library: library) }
                return true
            } isTargeted: { dropTarget = $0 }

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 2) {
                    // en tête de la matière : un classeur par type (CM, TD…), dès qu'une séance est mise en page
                    if folder.isRoot {
                        let kinds = Binder.kinds(folder.id, library: library)
                        if !kinds.isEmpty {
                            HStack(spacing: 10) {
                                ForEach(kinds, id: \.self) { k in BinderCard(subject: folder.id, kind: k) }
                                if kinds.count == 1 { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                            }
                            .padding(.leading, CGFloat(depth) * 22 + 28)
                            .uiPadding(.trailing, 6)
                            .uiPadding(.top, 2)
                            .uiPadding(.bottom, 8)
                        }
                    }
                    ForEach(kids) { k in
                        AnyView(FolderSection(folder: k, depth: depth + 1, sort: sort, collapsed: collapsed,
                                              onToggle: onToggle, onDelete: onDelete))
                    }
                    if own.isEmpty && kids.isEmpty {
                        Text("Vide. Glisse un cours ou un dossier ici.")
                            .uiFont(12.5).foregroundStyle(.secondary)
                            .padding(.leading, CGFloat(depth) * 22 + 30).uiPadding(.vertical, 4)
                    } else {
                        ForEach(own) { s in CourseRow(session: s, indent: CGFloat(depth) * 22) }
                    }
                }
            }
        }
    }
}

/// Glisser-déposer : « s:<id> » pour un cours, « f:<id> » pour un dossier.
enum DropPayload {
    @MainActor static func handle(_ raw: String, into folder: UUID, state: AppState, library: LibraryStore) {
        if raw.hasPrefix("f:"), let id = UUID(uuidString: String(raw.dropFirst(2))) {
            library.moveFolder(id, to: folder)
        } else if let id = UUID(uuidString: raw.hasPrefix("s:") ? String(raw.dropFirst(2)) : raw) {
            state.move(id, to: folder)
        }
    }
}

struct CourseRow: View {
    let session: Session
    var indent: CGFloat = 0
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var confirmDelete = false
    @State private var hover = false

    var body: some View {
        Button { state.go(.course(session.id)) } label: {
            HStack(spacing: 12) {
                Text(session.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Button { state.askRewrite([session.id], label: session.title) } label: {
                    Image(systemName: "sparkles").uiFont(12)
                }
                .buttonStyle(PressStyle())
                .foregroundStyle(.secondary)
                .opacity(hover ? 1 : 0)
                .help("Mise en page IA de ce cours")
                Text(Fmt.long(session.duration)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                Text(Fmt.dayShort.string(from: session.when)).foregroundStyle(.secondary).lineLimit(1).frame(width: 74, alignment: .trailing)
                CourseStatus(session: session).frame(width: 104, alignment: .trailing)
            }
            .uiFont(13.5)
            .uiPadding(.vertical, 8)
            .padding(.leading, 28 + indent)
            .uiPadding(.trailing, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
        .onHover { hover = $0 }
        .draggable("s:" + session.id.uuidString)
        .courseMenu(session)
    }
}

struct CourseCardItem: View {
    let session: Session
    let color: Color
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var confirmDelete = false

    var body: some View {
        Button { state.go(.course(session.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(session.kind ?? "CM") · \(Fmt.relativeDay(session.when))").uiFont(11.5, weight: .semibold).foregroundStyle(color)
                Text(session.title).uiFont(14, weight: .semibold).lineLimit(2).multilineTextAlignment(.leading)
                HStack {
                    Text(Fmt.long(session.duration))
                    Spacer()
                    CourseStatus(session: session)
                }
                .uiFont(12).foregroundStyle(.secondary)
            }
            .uiPadding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12).fill(color).uiHeight(5) }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .draggable("s:" + session.id.uuidString)
        .courseMenu(session)
    }
}

struct CourseStatus: View {
    let session: Session
    var body: some View {
        Group {
            if session.status == .running {
                Text("en cours").foregroundStyle(.orange).fontWeight(.semibold)
            } else if session.isRead {
                Text("lu")
            } else if session.lastPosition > 5 {
                Text("repris à \(Fmt.time(session.lastPosition))")
            } else {
                Text("pas encore lu")
            }
        }
        .uiFont(12)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Clic droit sur un cours (liste, cartes, récents, recherche).
struct CourseContextMenu: View {
    let session: Session
    @Binding var confirmDelete: Bool
    @Binding var renaming: Bool
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        Button("Ouvrir") { state.go(.course(session.id)) }
        Button("Renommer…") { renaming = true }
        Divider()
        Menu("Ranger dans") {
            FolderMenuItems { state.move(session.id, to: $0) }
            Divider()
            Button("Nouvelle matière…") { state.newSubject(for: session.id) }
            if let f = session.subjectID { Button("Nouveau dossier ici…") { state.newSubject(for: session.id, parent: f) } }
            Button("À ranger") { state.move(session.id, to: nil) }
        }
        Menu("Type") {
            ForEach(Kinds.all, id: \.self) { k in
                Button(session.kind == k ? "✓ \(k)" : k) { state.setKind(session.id, k) }
            }
        }
        Button("Proposer un nom et un rangement") { state.analyze(session, force: true) }
        Button("Mise en page IA…") { state.askRewrite([session.id], label: session.title) }
        Divider()
        if session.isRead {
            Button("Marquer comme non lu") { setPosition(0) }
        } else {
            Button("Marquer comme lu") { setPosition(session.duration) }
        }
        Button("Copier le texte") { CourseExport.copy(session) }
        Menu("Exporter") {
            Button("Texte (.txt)…") { CourseExport.export(session, srt: false, folderPath: library.path(of: session.subjectID)) }
            Button("Sous-titres (.srt)…") { CourseExport.export(session, srt: true, folderPath: library.path(of: session.subjectID)) }
        }
        if let a = session.audioFile {
            Button("Afficher l'audio dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.audioURL(a)]) }
        }
        Divider()
        Button("Supprimer…", role: .destructive) { confirmDelete = true }
    }

    private func setPosition(_ t: Double) {
        guard var s = library.session(session.id) else { return }
        s.lastPosition = t
        library.save(s)
    }
}

/// Ajoute à une ligne de cours : clic droit, renommage et confirmation de suppression.
struct CourseMenuModifier: ViewModifier {
    let session: Session
    @EnvironmentObject var library: LibraryStore
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var newTitle = ""

    func body(content: Content) -> some View {
        content
            .contextMenu { CourseContextMenu(session: session, confirmDelete: $confirmDelete, renaming: $renaming) }
            .confirmationDialog("Supprimer « \(session.title) » ?", isPresented: $confirmDelete) {
                Button("Supprimer le texte et l'audio", role: .destructive) { library.delete(session) }
            } message: { Text("Cette action est définitive.") }
            .alert("Renommer le cours", isPresented: $renaming) {
                TextField("Nom du cours", text: $newTitle)
                Button("Renommer") {
                    let t = newTitle.trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty, var s = library.session(session.id) {
                        s.title = t
                        library.save(s)
                    }
                }
                Button("Annuler", role: .cancel) {}
            }
            .onChange(of: renaming) { _, on in if on { newTitle = session.title } }
    }
}

extension View {
    func courseMenu(_ s: Session) -> some View { modifier(CourseMenuModifier(session: s)) }
}

/// Clic droit (et menu •••) sur un dossier ou une matière.
struct FolderContextMenu: View {
    let folder: Subject
    var onDelete: (Subject) -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    static let colorNames = ["Bleu", "Orange", "Vert", "Violet", "Rose", "Turquoise", "Jaune", "Rouge", "Indigo", "Cyan", "Gris"]

    var body: some View {
        Button("Nouveau sous-dossier…") { state.newSubject(parent: folder.id) }
        if folder.isRoot { Button("Nouvelle matière…") { state.newSubject() } }
        Divider()
        Button(folder.isRoot ? "Modifier la matière…" : "Renommer / modifier le dossier…") { state.editingSubject = folder }
        if folder.isRoot {
            Menu("Couleur") {
                ForEach(Array(Subject.palette.enumerated()), id: \.offset) { i, hex in
                    Button((folder.colorHex == hex ? "✓ " : "") + Self.colorNames[i % Self.colorNames.count]) {
                        var f = folder
                        f.colorHex = hex
                        library.saveSubject(f)
                    }
                }
            }
        }
        let ids = Set([folder.id] + library.descendants(of: folder.id).map(\.id))
        let courses = library.sessions.filter { $0.subjectID.map(ids.contains) == true && !$0.needsFiling }
        if !courses.isEmpty {
            Button("Mise en page IA des \(courses.count) cours…") {
                state.askRewrite(courses.map(\.id), label: "\(courses.count) cours de « \(folder.name) »")
            }
        }
        Menu("Déplacer vers") {
            if !folder.isRoot { Button("Mes cours (en faire une matière)") { library.moveFolder(folder.id, to: nil) } }
            FolderMenuItems { library.moveFolder(folder.id, to: $0) }
        }
        let toFile = library.sessions.filter { $0.needsFiling && $0.suggestion?.subjectID == library.root(of: folder.id)?.id }
        if !toFile.isEmpty {
            Button("Ranger ici les \(toFile.count) cours proposés pour cette matière") {
                for s in toFile { state.move(s.id, to: folder.id) }
            }
        }
        Divider()
        Button("Supprimer…", role: .destructive) { onDelete(folder) }
    }
}

/// Résultats de recherche dans tous les cours (titre et texte).
struct SearchResults: View {
    struct Hit: Identifiable {
        let session: Session
        /// Tous les passages du cours qui contiennent le mot.
        let passages: [Segment]
        var id: UUID { session.id }
    }

    let query: String
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let q = Words.norm(query)
        let hits: [Hit] = library.sessions.compactMap { s in
            let found = s.segments.filter { Words.norm($0.text).contains(q) }
            if !found.isEmpty || Words.norm(s.title).contains(q) { return Hit(session: s, passages: found) }
            return nil
        }
        let total = hits.reduce(0) { $0 + $1.passages.count }
        VStack(alignment: .leading, spacing: 4) {
            Text(hits.isEmpty ? "Aucun cours ne contient « \(query) »." : "\(total) passage\(total > 1 ? "s" : "") dans \(hits.count) cours")
                .uiFont(12.5, weight: .semibold).foregroundStyle(.secondary)
            ForEach(hits) { hit in
                Button {
                    state.findText = query
                    state.go(.course(hit.session.id))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(hit.session.title).uiFont(14, weight: .semibold)
                            Text(library.path(of: hit.session.subjectID) ?? "à ranger").uiFont(12.5).foregroundStyle(.secondary)
                            Spacer()
                            if hit.passages.count > 1 {
                                Text("\(hit.passages.count) passages").uiFont(12).foregroundStyle(.secondary)
                            }
                        }
                        // chaque passage trouvé, avec son heure (les 4 premiers ; tous dans le cours)
                        ForEach(hit.passages.prefix(4)) { seg in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(Fmt.stamp(seg)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.tertiary)
                                    .frame(width: 48, alignment: .leading)
                                Text(highlight(excerpt(seg.text, query), query)).uiFont(13).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        if hit.passages.count > 4 {
                            Text("et \(hit.passages.count - 4) autre\(hit.passages.count - 4 > 1 ? "s" : "") dans le cours…")
                                .uiFont(12).foregroundStyle(.tertiary)
                        }
                    }
                    .uiPadding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButton())
                .courseMenu(hit.session)
            }
        }
    }

    private func excerpt(_ text: String, _ q: String) -> String {
        guard let r = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { return text }
        let start = text.index(r.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(r.upperBound, offsetBy: 120, limitedBy: text.endIndex) ?? text.endIndex
        return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
    }

    private func highlight(_ text: String, _ q: String) -> AttributedString {
        var a = AttributedString(text)
        if let r = a.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            a[r].backgroundColor = Color.yellow.opacity(0.45)
            a[r].foregroundColor = Color.primary
        }
        return a
    }
}
