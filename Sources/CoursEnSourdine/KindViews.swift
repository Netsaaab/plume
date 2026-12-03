import SwiftUI

/// Créer un type de séance (TP, Colle…) et, si on le souhaite, un sous-dossier à son nom dans les matières.
/// En mode `existing`, crée seulement les sous-dossiers pour des types déjà là.
struct KindForm: View {
    var existing = false
    var onDone: (String?) -> Void
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @State private var name = ""
    @State private var makeFolders = false
    @State private var chosenKinds: Set<String> = []
    @State private var chosenSubjects: Set<UUID> = []

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showSubjects: Bool { (existing || makeFolders) && !library.roots.isEmpty }
    private var canApply: Bool {
        existing ? !chosenKinds.isEmpty && !chosenSubjects.isEmpty : !cleanName.isEmpty && (!makeFolders || !chosenSubjects.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "Sous-dossiers par type de séance" : "Nouveau type de séance")
                .font(.system(size: 17, weight: .bold))
            if existing {
                Text("Choisis les types, puis les matières où leur créer un dossier. Les cours déjà rangés de ce type y sont déplacés.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 6) {
                    ForEach(Kinds.all, id: \.self) { k in
                        Button { toggle(&chosenKinds, k) } label: {
                            Label(k, systemImage: chosenKinds.contains(k) ? "checkmark" : "plus")
                        }
                        .buttonStyle(ChipButton(selected: chosenKinds.contains(k)))
                    }
                }
            } else {
                TextField("ex. TP, Conférence, Colle, Séminaire…", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if canApply { apply() } }
                if !library.roots.isEmpty {
                    Toggle(cleanName.isEmpty ? "Créer aussi un sous-dossier à son nom dans mes matières"
                                             : "Créer aussi un sous-dossier « \(cleanName) » dans mes matières", isOn: $makeFolders)
                        .toggleStyle(.checkbox).font(.system(size: 13))
                }
            }
            if showSubjects {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Matières").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                        Spacer()
                        let all = chosenSubjects.count == library.roots.count
                        Button(all ? "Tout décocher" : "Tout cocher") {
                            chosenSubjects = all ? [] : Set(library.roots.map(\.id))
                        }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(library.roots) { s in
                                Toggle(isOn: Binding(get: { chosenSubjects.contains(s.id) },
                                                     set: { on in if on { chosenSubjects.insert(s.id) } else { chosenSubjects.remove(s.id) } })) {
                                    HStack(spacing: 7) {
                                        SubjectDot(color: s.color, size: 9, square: true)
                                        Text(s.name).lineLimit(1)
                                    }
                                }
                                .toggleStyle(.checkbox).font(.system(size: 13))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 190)
                }
            }
            HStack {
                Spacer()
                Button("Annuler") { onDone(nil) }.buttonStyle(OutlineButton())
                Button(existing ? "Créer les dossiers" : "Créer") { apply() }
                    .buttonStyle(PrimaryButton())
                    .disabled(!canApply)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onAppear { chosenSubjects = Set(library.roots.map(\.id)) }
    }

    private func toggle(_ set: inout Set<String>, _ k: String) {
        if set.contains(k) { set.remove(k) } else { set.insert(k) }
    }

    private func apply() {
        var kinds: [String] = []
        var created: String?
        if existing {
            kinds = Kinds.all.filter(chosenKinds.contains)
        } else {
            let k = Kinds.add(cleanName)
            created = k
            if makeFolders { kinds = [k] }
        }
        let n = kinds.isEmpty ? 0 : library.addKindFolders(kinds, in: chosenSubjects)
        if let created {
            state.notice = n > 0 ? "Type « \(created) » créé, avec \(n) sous-dossier\(n > 1 ? "s" : "")." : "Type « \(created) » créé."
        } else if !kinds.isEmpty {
            state.notice = n == 0 ? "Ces dossiers existent déjà." : "\(n) sous-dossier\(n > 1 ? "s" : "") créé\(n > 1 ? "s" : "")."
        }
        onDone(created)
    }
}

/// Dans la présentation et la fenêtre « matières trouvées » : sous-dossiers par type, au choix.
struct KindFolderChoice: View {
    @Binding var enabled: Bool
    @Binding var chosen: Set<String>
    @State private var kinds = Kinds.all
    @State private var newKind = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Créer dans chaque matière un sous-dossier par type de séance", isOn: $enabled)
                .toggleStyle(.checkbox).font(.system(size: 13))
            if enabled {
                FlowLayout(spacing: 6) {
                    ForEach(kinds, id: \.self) { k in
                        Button {
                            if chosen.contains(k) { chosen.remove(k) } else { chosen.insert(k) }
                        } label: {
                            Label(k, systemImage: chosen.contains(k) ? "checkmark" : "plus")
                        }
                        .buttonStyle(ChipButton(selected: chosen.contains(k)))
                    }
                    TextField("+ type", text: $newKind)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .frame(width: 100)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Color.primary.opacity(0.3)))
                        .onSubmit {
                            let k = newKind.trimmingCharacters(in: .whitespaces)
                            guard !k.isEmpty else { return }
                            let name = Kinds.add(k)
                            kinds = Kinds.all
                            chosen.insert(name)
                            newKind = ""
                        }
                }
                .padding(.leading, 20)
                Text("Coche les types qui auront leur dossier. Tu pourras en ajouter d'autres plus tard dans les réglages.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).padding(.leading, 20)
            }
        }
        .onAppear {
            kinds = Kinds.all
            if chosen.isEmpty { chosen = Set(kinds) }
        }
    }
}

/// Une matière dans les réglages : clic pour la modifier, poubelle au survol pour la supprimer.
struct SubjectChip: View {
    let subject: Subject
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var hover = false
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 6) {
            Button { state.editingSubject = subject } label: {
                HStack(spacing: 7) {
                    SubjectDot(color: subject.color, size: 10, square: true)
                    Text(subject.name)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { confirm = true } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .allowsHitTesting(hover)
            .help("Supprimer la matière")
        }
        .font(.system(size: 12.5))
        .padding(.leading, 11).padding(.trailing, 7)
        .frame(height: 28)
        .background(hover ? Color.soft : Color.page, in: Capsule())
        .overlay(Capsule().stroke(hover ? Color.red.opacity(0.35) : Color.line))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .contextMenu {
            Button("Modifier la matière…") { state.editingSubject = subject }
            Button("Nouveau sous-dossier…") { state.newSubject(parent: subject.id) }
            Button("Voir ses cours") { state.go(.courses) }
            Divider()
            Button("Supprimer la matière…", role: .destructive) { confirm = true }
        }
        .confirmationDialog("Supprimer la matière « \(subject.name) » ?", isPresented: $confirm) {
            Button("Supprimer", role: .destructive) { library.deleteSubject(subject) }
            Button("Annuler", role: .cancel) {}
        } message: {
            let n = library.sessions.filter { s in
                s.subjectID.map { Set([subject.id] + library.descendants(of: subject.id).map(\.id)).contains($0) } == true
            }.count
            Text(n == 0 ? "Ses sous-dossiers sont aussi supprimés."
                        : "Ses sous-dossiers sont aussi supprimés. Ses \(n) cours ne sont pas effacés : ils passent dans « À ranger ».")
        }
    }
}
