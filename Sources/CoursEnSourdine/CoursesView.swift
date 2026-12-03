import SwiftUI

struct CoursesView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(Pref.semester) private var semester = "Tout"
    @AppStorage(Pref.sort) private var sort = "recent"
    @AppStorage("collapsedSubjects") private var collapsedRaw = ""
    @State private var search = ""
    @State private var toDelete: Subject?

    private var collapsed: Set<String> { Set(collapsedRaw.split(separator: ",").map(String.init)) }

    private func toggle(_ id: UUID) {
        var c = collapsed
        if c.contains(id.uuidString) { c.remove(id.uuidString) } else { c.insert(id.uuidString) }
        collapsedRaw = c.joined(separator: ",")
    }

    private var semesters: [String] {
        let used = Set(library.roots.map(\.semester))
        return Subject.semesters.filter(used.contains) + used.subtracting(Subject.semesters).sorted()
    }

    static func semesterLabel(_ s: String) -> String { Subject.semesterLabel(s) }

    private var visibleSubjects: [Subject] {
        library.roots
            .filter { semester == "Tout" || $0.semester == semester || !semesters.contains(semester) }
    }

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
                    Text("Mes cours").font(.system(size: 26, weight: .bold))
                    Spacer()
                    SearchField(prompt: "Rechercher un mot", text: $search).frame(width: 220)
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
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                    Menu {
                        Button("Nouvelle matière…") { state.newSubject() }
                        Menu("Nouveau dossier dans") {
                            FolderMenuItems { state.newSubject(parent: $0) }
                        }
                        if schedule.isConfigured {
                            Divider()
                            Button("Créer les matières depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                        }
                    } label: {
                        Text("+ Nouveau")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                }
                if semesters.count > 1 {
                    PillPicker(options: semesters.map { ($0, Self.semesterLabel($0)) } + [("Tout", "Tout")], selection: $semester)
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
                            Text("Aucun cours pour l'instant.").font(.system(size: 15, weight: .semibold))
                            Text("Dépose un enregistrement sur l'accueil, colle un lien ou écoute une application : le cours sera transcrit puis rangé ici.")
                                .foregroundStyle(.secondary)
                            Button("Transcrire un cours") { state.home() }.buttonStyle(PrimaryButton()).padding(.top, 6)
                        }
                        .padding(.top, 20)
                    } else if library.roots.isEmpty {
                        HStack {
                            Text("Crée tes matières (« + Matière ») : chaque cours y sera rangé, avec sa couleur.")
                                .foregroundStyle(.secondary)
                            if schedule.isConfigured {
                                Button("Les créer depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                                    .buttonStyle(OutlineButton(compact: true))
                            }
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .frame(maxWidth: 880)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 30)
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
            Text("À ranger · \(toFile.count)").font(.system(size: 13.5, weight: .semibold))
            ForEach(toFile.prefix(8)) { s in ToFileRow(session: s) }
            if toFile.count > 8 {
                Text("et \(toFile.count - 8) autres…").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.softer, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])).foregroundStyle(Color.primary.opacity(0.2)))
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
            .font(.system(size: 13.5))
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
            .padding(.horizontal, 10)
            .frame(height: 30)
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
        if folder.layout == .bySession { return list.sorted { $0.when < $1.when } }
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
                            .font(.system(size: 10, weight: .bold)).frame(width: 12)
                        if folder.isRoot {
                            Image(systemName: folder.icon).font(.system(size: 12)).foregroundStyle(folder.onColor)
                                .frame(width: 22, height: 22).background(color, in: RoundedRectangle(cornerRadius: 6))
                        } else {
                            Image(systemName: folder.icon == "book.closed" ? "folder" : folder.icon)
                                .font(.system(size: 14)).foregroundStyle(color).frame(width: 22, height: 22)
                        }
                        Text(folder.name).font(.system(size: folder.isRoot ? 14.5 : 13.5, weight: .semibold))
                        Text("\(all.count) cours · \(Fmt.long(all.reduce(0) { $0 + $1.duration }))")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                if !all.isEmpty {
                    Button { state.askRewrite(all.map(\.id), label: "\(all.count) cours de « \(folder.name) »") } label: {
                        Image(systemName: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Mise en page IA de tous les cours de « \(folder.name) »")
                }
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
            .padding(.horizontal, 6)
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
                ForEach(kids) { k in
                    AnyView(FolderSection(folder: k, depth: depth + 1, sort: sort, collapsed: collapsed,
                                          onToggle: onToggle, onDelete: onDelete))
                }
                if own.isEmpty && kids.isEmpty {
                    Text("Vide. Glisse un cours ou un dossier ici.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .padding(.leading, CGFloat(depth) * 22 + 30).padding(.vertical, 4)
                } else if folder.layout == .cards && !own.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                        ForEach(own) { s in CourseCardItem(session: s, color: color) }
                    }
                    .padding(.leading, CGFloat(depth) * 22 + 28)
                    .padding(.vertical, 4)
                } else {
                    ForEach(own) { s in CourseRow(session: s, indent: CGFloat(depth) * 22) }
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

    var body: some View {
        Button { state.go(.course(session.id)) } label: {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(Color.secondary.opacity(0.5)).frame(width: 14)
                Text(session.kind ?? "CM")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 18)
                    .background(Color.soft, in: RoundedRectangle(cornerRadius: 5))
                Text(session.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(Fmt.long(session.duration)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
                Text(Fmt.relativeDay(session.when)).foregroundStyle(.secondary).frame(width: 74, alignment: .trailing)
                CourseStatus(session: session).frame(width: 104, alignment: .trailing)
            }
            .font(.system(size: 13.5))
            .padding(.vertical, 8)
            .padding(.leading, 22 + indent)
            .padding(.trailing, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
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
                Text("\(session.kind ?? "CM") · \(Fmt.relativeDay(session.when))").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(color)
                Text(session.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                HStack {
                    Text(Fmt.long(session.duration))
                    Spacer()
                    CourseStatus(session: session)
                }
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12).fill(color).frame(height: 5) }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        .font(.system(size: 12))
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
        Menu("Présentation des cours") {
            ForEach(Subject.Layout.allCases) { l in
                Button((folder.layout == l ? "✓ " : "") + l.label) {
                    var f = folder
                    f.layout = l
                    library.saveSubject(f)
                }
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
        let snippet: String?
        var id: UUID { session.id }
    }

    let query: String
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let q = Words.norm(query)
        let hits: [Hit] = library.sessions.compactMap { s in
            if let seg = s.segments.first(where: { Words.norm($0.text).contains(q) }) { return Hit(session: s, snippet: seg.text) }
            if Words.norm(s.title).contains(q) { return Hit(session: s, snippet: nil) }
            return nil
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(hits.isEmpty ? "Aucun cours ne contient « \(query) »." : "\(hits.count) cours")
                .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(hits) { hit in
                let subj = library.root(of: hit.session.subjectID)
                Button {
                    state.findText = query
                    state.go(.course(hit.session.id))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            SubjectDot(color: subj?.color ?? .secondary)
                            Text(hit.session.title).font(.system(size: 14, weight: .semibold))
                            Text(library.path(of: hit.session.subjectID) ?? "à ranger").font(.system(size: 12.5)).foregroundStyle(.secondary)
                        }
                        if let t = hit.snippet {
                            Text(highlight(t, query)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowButton())
                .courseMenu(hit.session)
            }
        }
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
