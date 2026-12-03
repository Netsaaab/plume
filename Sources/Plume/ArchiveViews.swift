import SwiftUI

/// Archiver l'année : tout part dans « Archives/<année> », bien rangé ; l'app repart de zéro.
struct ArchiveYearSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var label = LibraryStore.currentYearLabel()
    @State private var keepSubjects = true
    @State private var confirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "archivebox").uiFont(18)
                    .uiFrame(width: 40, height: 40).background(Color.soft, in: RoundedRectangle(cornerRadius: 11))
                Text("Archiver l'année").uiFont(19, weight: .bold)
            }
            Text("Tes \(library.sessions.count) cours et tes \(library.roots.count) matières sont mis de côté, rangés comme aujourd'hui, dans le dossier « Archives ». Rien n'est effacé : tu les retrouves dans Mes cours › + Nouveau › Années archivées, et tu peux les remettre à tout moment.")
                .uiFont(13).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Nom de l'année").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                TextField("2025-2026", text: $label).textFieldStyle(.roundedBorder).uiFrame(width: 200)
            }
            Toggle("Garder mes matières et leurs sous-dossiers (vides) pour la nouvelle année", isOn: $keepSubjects)
                .toggleStyle(.checkbox).uiFont(13)
            if library.archiveLabels.contains(label.trimmingCharacters(in: .whitespaces)) {
                Label("Cette année existe déjà dans les archives : les cours s'y ajouteront.", systemImage: "info.circle")
                    .uiFont(12).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton())
                Button("Archiver…") { confirm = true }
                .buttonStyle(PrimaryButton())
                .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty || library.sessions.isEmpty && library.roots.isEmpty)
            }
        }
        .uiPadding(24)
        .uiFrame(width: 520)
        .confirmationDialog("Archiver l'année \(label.trimmingCharacters(in: .whitespaces)) ?", isPresented: $confirm) {
            Button("Archiver l'année", role: .destructive) {
                library.archiveYear(label, keepSubjects: keepSubjects)
                state.notice = "Année \(label.trimmingCharacters(in: .whitespaces)) archivée. Bonne rentrée !"
                dismiss()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Tes \(library.sessions.count) cours quittent Mes cours et l'accueil pour les archives. Tu pourras les remettre à tout moment.")
        }
    }
}

/// Une année archivée : ses matières, ses dossiers et ses cours, en lecture.
struct ArchiveView: View {
    let label: String
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @State private var confirmRestore = false

    private var courses: [Session] { library.archivedSessions.filter { $0.archive == label } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Année \(label)").uiFont(26, weight: .bold)
                        Text("Archivée · \(courses.count) cours").uiFont(13).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Remettre dans l'année en cours…") { confirmRestore = true }.buttonStyle(OutlineButton())
                }
                ForEach(library.archivedRoots(label)) { subj in
                    folder(subj, depth: 0)
                }
                let loose = courses.filter { library.subject($0.subjectID) == nil }
                if !loose.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("À ranger").uiFont(15, weight: .semibold)
                        ForEach(loose) { row($0, indent: 0) }
                    }
                }
                if courses.isEmpty {
                    Text("Aucun cours dans cette année.").foregroundStyle(.secondary)
                }
            }
            .uiMaxWidth(820)
            .uiPadding(.horizontal, 24)
            .uiPadding(.vertical, 22)
            .frame(maxWidth: .infinity)
        }
        .confirmationDialog("Remettre l'année \(label) dans l'année en cours ?", isPresented: $confirmRestore) {
            Button("Remettre") {
                library.restoreYear(label)
                state.notice = "L'année \(label) est de retour dans Mes cours."
                state.go(.courses)
            }
        } message: {
            Text("Ses cours retrouvent leurs matières ; les matières de même nom sont réunies.")
        }
    }

    private func folder(_ f: Subject, depth: Int) -> AnyView {
        let own = courses.filter { $0.subjectID == f.id }.sorted { $0.when > $1.when }
        return AnyView(VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: depth == 0 ? f.icon : "folder")
                    .foregroundStyle(Color(hex: library.color(of: f.id) ?? f.colorHex))
                Text(f.name).uiFont(depth == 0 ? 16 : 14, weight: .semibold)
            }
            .uiPadding(.leading, CGFloat(depth) * 22)
            .uiPadding(.top, depth == 0 ? 6 : 2)
            ForEach(own) { row($0, indent: CGFloat(depth + 1) * 22) }
            ForEach(library.children(of: f.id)) { c in folder(c, depth: depth + 1) }
        })
    }

    private func row(_ s: Session, indent: CGFloat) -> some View {
        Button { state.go(.course(s.id)) } label: {
            HStack(spacing: 10) {
                if let k = s.kind { Text(k).uiFont(11, weight: .semibold).foregroundStyle(.secondary) }
                Text(s.title).uiFont(13.5).lineLimit(1)
                Spacer()
                Text(Fmt.long(s.duration)).uiFont(12).foregroundStyle(.secondary)
                Text(Fmt.dayShort.string(from: s.when)).uiFont(12).foregroundStyle(.secondary)
            }
            .uiPadding(.vertical, 6)
            .uiPadding(.horizontal, 10)
            .contentShape(Rectangle())
            .hoverFill(RoundedRectangle(cornerRadius: 8), 0.05)
        }
        .buttonStyle(PressStyle())
        .uiPadding(.leading, indent)
    }
}
