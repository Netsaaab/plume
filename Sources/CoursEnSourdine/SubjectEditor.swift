import SwiftUI

/// Personnaliser une matière : nom, semestre, couleur, icône, présentation, mots-clés.
struct SubjectEditor: View {
    @State var subject: Subject
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var newKeyword = ""
    @State private var customColor: Color
    @State private var confirmDelete = false

    init(subject: Subject) {
        _subject = State(initialValue: subject)
        _customColor = State(initialValue: Color(hex: subject.colorHex))
    }

    private var isNew: Bool { library.subject(subject.id) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: subject.icon)
                    .font(.system(size: 18))
                    .foregroundStyle(subject.onColor)
                    .frame(width: 44, height: 44)
                    .background(subject.color, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 2) {
                    Text(subject.isRoot ? (isNew ? "Nouvelle matière" : "Modifier la matière") : (isNew ? "Nouveau dossier" : "Modifier le dossier"))
                        .font(.system(size: 19, weight: .bold))
                    if let p = subject.parentID, let path = library.path(of: p) {
                        Text("Dans « \(path) »").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                field("Nom") {
                    TextField(subject.isRoot ? "ex. Droit des sociétés" : "ex. TD, Fiches, Partiels…", text: $subject.name).textFieldStyle(.roundedBorder)
                }
                if subject.isRoot {
                field("Semestre") {
                    Picker("", selection: $subject.semester) {
                        ForEach(Subject.semesters, id: \.self) { Text(CoursesView.semesterLabel($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
                }
            }
            if !subject.isRoot {
                HStack(spacing: 8) {
                    Text("Suggestions :").font(.system(size: 12)).foregroundStyle(.secondary)
                    ForEach(Kinds.all + ["Fiches", "Partiels"], id: \.self) { k in
                        Button(k) { subject.name = k }.buttonStyle(ChipButton())
                    }
                }
            }

            if subject.isRoot {
            field("Couleur") {
                HStack(spacing: 9) {
                    ForEach(Subject.palette, id: \.self) { hex in
                        Button { subject.colorHex = hex; customColor = Color(hex: hex) } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 26, height: 26)
                                .overlay(Circle().stroke(Color.page, lineWidth: 2).padding(-1))
                                .overlay(Circle().stroke(subject.colorHex == hex ? Color(hex: hex) : Color.clear, lineWidth: 2).padding(-4))
                        }
                        .buttonStyle(.plain)
                    }
                    ColorPicker("", selection: $customColor, supportsOpacity: false)
                        .labelsHidden()
                        .help("Couleur personnalisée")
                        .onChange(of: customColor) { _, c in subject.colorHex = c.hexString }
                }
            }
            }

            field("Icône") {
                HStack(spacing: 8) {
                    ForEach(Subject.icons, id: \.self) { name in
                        Button { subject.icon = name } label: {
                            Image(systemName: name)
                                .font(.system(size: 16))
                                .frame(width: 40, height: 40)
                                .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(subject.icon == name ? Color.primary : Color.line, lineWidth: subject.icon == name ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            field("Présentation des cours") {
                PillPicker(options: Subject.Layout.allCases.map { ($0, $0.label) }, selection: $subject.layout)
            }

            if subject.isRoot {
            field("Reconnaître dans l'emploi du temps et les cours les mots") {
                FlowLayout(spacing: 6) {
                    ForEach(subject.keywords, id: \.self) { k in
                        HStack(spacing: 5) {
                            Text(k)
                            Button { subject.keywords.removeAll { $0 == k } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                .buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Color.soft, in: Capsule())
                    }
                    TextField("+ mot-clé", text: $newKeyword)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .frame(width: 120)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Color.primary.opacity(0.3)))
                        .onSubmit(addKeyword)
                }
                Text("Le nom de la matière compte déjà. Ajoute ses abréviations ou l'intitulé exact de ton emploi du temps (ex. « DSoc », « Droit des affaires 2 »).")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            }

            HStack {
                if !isNew {
                    Button("Supprimer…", role: .destructive) { confirmDelete = true }
                        .buttonStyle(.plain).foregroundStyle(.red).font(.system(size: 13))
                }
                Spacer()
                Button("Annuler") {
                    state.assignNewSubjectTo = nil
                    dismiss()
                }
                .buttonStyle(OutlineButton())
                Button("Enregistrer") {
                    addKeyword()
                    subject.name = subject.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let wasNew = isNew
                    library.saveSubject(subject)
                    if wasNew, let course = state.assignNewSubjectTo { state.move(course, to: subject.id) }
                    state.assignNewSubjectTo = nil
                    dismiss()
                }
                .buttonStyle(PrimaryButton())
                .disabled(subject.name.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 540)
        .confirmationDialog("Supprimer « \(subject.name) » ?", isPresented: $confirmDelete) {
            Button("Supprimer le dossier", role: .destructive) {
                library.deleteSubject(subject)
                dismiss()
            }
        } message: {
            Text(subject.isRoot ? "Ses sous-dossiers sont supprimés. Les cours ne sont pas supprimés : ils passent dans « À ranger »."
                 : "Ses sous-dossiers sont supprimés. Les cours ne sont pas supprimés : ils remontent dans le dossier parent.")
        }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func addKeyword() {
        let k = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !subject.keywords.contains(k) else { newKeyword = ""; return }
        subject.keywords.append(k)
        newKeyword = ""
    }
}
