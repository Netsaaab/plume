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
        let used = Set(library.subjects.map(\.semester))
        return Subject.semesters.filter(used.contains) + used.subtracting(Subject.semesters).sorted()
    }

    static func semesterLabel(_ s: String) -> String { Subject.semesterLabel(s) }

    private var visibleSubjects: [Subject] {
        library.subjects
            .filter { semester == "Tout" || $0.semester == semester || !semesters.contains(semester) }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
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
                    Button("+ Matière") { state.newSubject() }.buttonStyle(OutlineButton())
                }
                if semesters.count > 1 {
                    PillPicker(options: semesters.map { ($0, Self.semesterLabel($0)) } + [("Tout", "Tout")], selection: $semester)
                }
                if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                    SearchResults(query: search)
                } else {
                    if !toFile.isEmpty { toFileBox }
                    ForEach(visibleSubjects) { subj in
                        SubjectSection(subject: subj, sessions: sessions(for: subj), collapsed: collapsed.contains(subj.id.uuidString),
                                       sort: sort, onToggle: { toggle(subj.id) }, onDelete: { toDelete = subj })
                    }
                    if library.sessions.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Aucun cours pour l'instant.").font(.system(size: 15, weight: .semibold))
                            Text("Dépose un enregistrement sur l'accueil, colle un lien ou écoute une application : le cours sera transcrit puis rangé ici.")
                                .foregroundStyle(.secondary)
                            Button("Transcrire un cours") { state.home() }.buttonStyle(PrimaryButton()).padding(.top, 6)
                        }
                        .padding(.top, 20)
                    } else if library.subjects.isEmpty {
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
        }
        .confirmationDialog("Supprimer la matière « \(toDelete?.name ?? "") » ?",
                            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            presenting: toDelete) { s in
            Button("Supprimer la matière", role: .destructive) { library.deleteSubject(s) }
        } message: { _ in
            Text("Ses cours ne sont pas supprimés : ils passent dans « À ranger ».")
        }
    }

    private func sessions(for subj: Subject) -> [Session] {
        let list = library.sessions.filter { $0.subjectID == subj.id && !$0.needsFiling }
        if subj.layout == .bySession { return list.sorted { $0.when < $1.when } }
        switch sort {
        case "oldest": return list.sorted { $0.when < $1.when }
        case "title": return list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case "longest": return list.sorted { $0.duration > $1.duration }
        default: return list.sorted { $0.when > $1.when }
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
                let target = library.subject(sug.subjectID)?.name ?? sug.newSubjectName
                Button(target.map { "Ranger dans \($0)" } ?? "Accepter le nom") { state.accept(session) }
                    .buttonStyle(PrimaryButton())
            } else if !session.analyzing {
                Button("Analyser") { state.analyze(session, force: true) }.buttonStyle(OutlineButton(compact: true))
            }
            Menu {
                ForEach(library.subjects) { subj in
                    Button(subj.name) { state.move(session.id, to: subj.id) }
                }
                if library.subjects.isEmpty { Text("Crée d'abord une matière") }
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
    }
}

struct SubjectSection: View {
    let subject: Subject
    let sessions: [Session]
    let collapsed: Bool
    let sort: String
    var onToggle: () -> Void
    var onDelete: () -> Void
    @EnvironmentObject var state: AppState
    @State private var dropTarget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Button(action: onToggle) {
                    HStack(spacing: 10) {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .bold)).frame(width: 12)
                        Image(systemName: subject.icon).font(.system(size: 12)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(subject.color, in: RoundedRectangle(cornerRadius: 6))
                        Text(subject.name).font(.system(size: 14.5, weight: .semibold))
                        Text("\(sessions.count) cours · \(Fmt.long(sessions.reduce(0) { $0 + $1.duration }))")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Menu {
                    Button("Modifier la matière…") { state.editingSubject = subject }
                    Divider()
                    Button("Supprimer la matière…", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .background(dropTarget ? subject.color.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .dropDestination(for: String.self) { items, _ in
                for i in items { if let id = UUID(uuidString: i) { state.move(id, to: subject.id) } }
                return true
            } isTargeted: { dropTarget = $0 }

            if !collapsed {
                if sessions.isEmpty {
                    Text("Aucun cours. Glisse un cours ici pour le ranger dans cette matière.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.leading, 30).padding(.vertical, 4)
                } else if subject.layout == .cards {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                        ForEach(sessions) { s in CourseCardItem(session: s, color: subject.color) }
                    }
                    .padding(.leading, 28)
                    .padding(.vertical, 4)
                } else {
                    ForEach(sessions) { s in CourseRow(session: s) }
                }
            }
        }
    }
}

struct CourseRow: View {
    let session: Session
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
            .padding(.leading, 22)
            .padding(.trailing, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
        .draggable(session.id.uuidString)
        .contextMenu { CourseContextMenu(session: session, confirmDelete: $confirmDelete) }
        .confirmationDialog("Supprimer « \(session.title) » ?", isPresented: $confirmDelete) {
            Button("Supprimer le texte et l'audio", role: .destructive) { library.delete(session) }
        } message: { Text("Cette action est définitive.") }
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
        .draggable(session.id.uuidString)
        .contextMenu { CourseContextMenu(session: session, confirmDelete: $confirmDelete) }
        .confirmationDialog("Supprimer « \(session.title) » ?", isPresented: $confirmDelete) {
            Button("Supprimer le texte et l'audio", role: .destructive) { library.delete(session) }
        } message: { Text("Cette action est définitive.") }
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

struct CourseContextMenu: View {
    let session: Session
    @Binding var confirmDelete: Bool
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        Button("Ouvrir") { state.go(.course(session.id)) }
        Menu("Changer de matière") {
            ForEach(library.subjects) { s in
                Button(s.name) { state.move(session.id, to: s.id) }
            }
            Divider()
            Button("Nouvelle matière…") { state.newSubject(for: session.id) }
            Button("À ranger") { state.move(session.id, to: nil) }
        }
        Menu("Type") {
            Button("Cours magistral (CM)") { state.setKind(session.id, "CM") }
            Button("Travaux dirigés (TD)") { state.setKind(session.id, "TD") }
        }
        Button("Proposer un nom") { state.analyze(session, force: true) }
        Divider()
        Button("Supprimer…", role: .destructive) { confirmDelete = true }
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
                let subj = library.subject(hit.session.subjectID)
                Button {
                    state.findText = query
                    state.go(.course(hit.session.id))
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            SubjectDot(color: subj?.color ?? .secondary)
                            Text(hit.session.title).font(.system(size: 14, weight: .semibold))
                            Text(subj?.name ?? "à ranger").font(.system(size: 12.5)).foregroundStyle(.secondary)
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
