import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Classeur : toutes les séances d'un même type (CM, TD…) d'une matière, mises en page, à la suite.
enum Binder {
    /// Les cours de la matière : ceux du dossier, puis chaque sous-dossier à son tour, du plus ancien au plus récent.
    @MainActor static func sessions(_ subject: UUID, _ kind: String = "", library: LibraryStore) -> [Session] {
        let folders = [subject] + library.descendants(of: subject).map(\.id)
        return folders.flatMap { f in
            library.sessions.filter { $0.subjectID == f && !$0.needsFiling }.sorted { $0.when < $1.when }
        }
    }

    /// Les types présents dans la matière qui ont au moins une mise en page, dans l'ordre des réglages.
    @MainActor static func kinds(_ subject: UUID, library: LibraryStore) -> [String] {
        let ids = Set([subject] + library.descendants(of: subject).map(\.id))
        let used = Set(library.sessions.filter { $0.subjectID.map(ids.contains) == true && !$0.needsFiling && !$0.rewrites.isEmpty }
            .map { $0.kind ?? "CM" })
        let ordered = Kinds.all.filter(used.contains)
        return ordered + used.subtracting(ordered).sorted()
    }

    /// Les parties du classeur : la matière (ses cours directs), puis chaque sous-dossier, avec leurs cours dans l'ordre.
    @MainActor static func groups(_ subject: UUID, library: LibraryStore) -> [(Subject, [Session])] {
        let folders = ([library.subject(subject)] + library.descendants(of: subject).map { Optional($0) }).compactMap { $0 }
        return folders.map { f in
            (f, library.sessions.filter { $0.subjectID == f.id && !$0.needsFiling }.sorted { $0.when < $1.when })
        }
        .filter { !$0.1.isEmpty }
    }

    /// « Séance 2 · Révocation… » → « Séance 2 »
    static func short(_ title: String) -> String {
        if let r = title.range(of: " · ") { return String(title[..<r.lowerBound]) }
        return title.count > 26 ? String(title.prefix(24)) + "…" : title
    }

    /// Ce que contient une sélection, en quelques mots : « Tout le classeur », « CM + TD », « CM + Séance 2 ».
    @MainActor static func label(_ ids: Set<UUID>, subject: UUID, library: LibraryStore) -> String {
        let gs = groups(subject, library: library)
        let all = gs.flatMap(\.1)
        guard !ids.isEmpty else { return "Rien de choisi" }
        if all.allSatisfy({ ids.contains($0.id) }) { return "Tout le classeur" }
        var parts: [String] = []
        for (f, list) in gs {
            let sel = list.filter { ids.contains($0.id) }
            if sel.isEmpty { continue }
            if sel.count == list.count, f.id != subject { parts.append(f.name) } else { parts += sel.map { short($0.title) } }
        }
        return parts.count > 3 ? parts.prefix(3).joined(separator: " + ") + " + …" : parts.joined(separator: " + ")
    }

    static func heading(_ s: Session, index: Int) -> String {
        "Séance \(index) · \(s.title) · \(Fmt.dayShort.string(from: s.when))"
    }

    /// Les mises en page à la suite, comme un seul cours (sans le nom des séances).
    static func markdown(_ list: [Session]) -> String {
        list.compactMap { $0.rewrites.last?.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// Le classeur entier, pour Word : un seul document.
    static func document(_ list: [Session]) -> NSAttributedString {
        RichText.attributed(markdown(list))
    }
}

/// Une carte de classeur, en tête de la matière dans Mes cours (proposition 124).
struct BinderCard: View {
    let subject: UUID
    let kind: String
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let list = Binder.sessions(subject, kind, library: library)
        let done = list.filter { !$0.rewrites.isEmpty }
        let last = done.last?.rewrites.last
        Button { state.go(.binder(subject, kind)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "books.vertical").uiFont(13).foregroundStyle(.secondary)
                    Text("Classeur \(kind)").uiFont(13.5, weight: .semibold)
                    Spacer(minLength: 6)
                    Text("Ouvrir").uiFont(12).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").uiFont(10, weight: .semibold).foregroundStyle(.tertiary)
                }
                Text("\(list.count) séance\(list.count > 1 ? "s" : "") · \(done.count) mise\(done.count > 1 ? "s" : "") en page"
                     + (last.map { " · " + ($0.style == .custom ? "Consigne libre" : $0.style.title) + " · " + $0.provider } ?? ""))
                    .uiFont(11.5).foregroundStyle(.secondary).lineLimit(1)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.line)
                        Capsule().fill(Color.primary.opacity(0.8))
                            .frame(width: g.size.width * CGFloat(done.count) / CGFloat(max(list.count, 1)))
                    }
                }
                .uiFrame(height: 4)
            }
            .uiPadding(.horizontal, 12)
            .uiPadding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Toutes les séances de \(kind) mises en page, à la suite")
    }
}

/// Une sélection enregistrée (« Partiel · CM + TD ») : les cours qu'elle contient.
struct BinderSelection: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var courses: [UUID]
}

enum BinderSelections {
    private static func key(_ subject: UUID) -> String { "binder.selections." + subject.uuidString }
    static func all(_ subject: UUID) -> [BinderSelection] {
        guard let s = UserDefaults.standard.string(forKey: key(subject)), let d = s.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([BinderSelection].self, from: d)) ?? []
    }
    static func save(_ list: [BinderSelection], _ subject: UUID) {
        if let d = try? JSONEncoder().encode(list), let s = String(data: d, encoding: .utf8) {
            UserDefaults.standard.set(s, forKey: key(subject))
        }
    }
}

/// Choisir sur quoi réviser : les sélections enregistrées, puis l'arbre des sous-dossiers et de leurs cours.
struct SelectionPicker: View {
    let subject: UUID
    @Binding var chosen: Set<UUID>
    var onDone: () -> Void
    @EnvironmentObject var library: LibraryStore
    @State private var saved: [BinderSelection] = []
    @State private var open: Set<UUID> = []
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        let gs = Binder.groups(subject, library: library)
        let all = Set(gs.flatMap(\.1).map(\.id))
        VStack(alignment: .leading, spacing: 0) {
            Text("MES SÉLECTIONS").uiFont(10.5, weight: .bold).tracking(0.7).foregroundStyle(.tertiary)
                .uiPadding(.horizontal, 10).uiPadding(.bottom, 4)
            pick("Tout le classeur", "\(all.count)", on: chosen == all) { chosen = all }
            ForEach(saved) { sel in
                pick(sel.name, "\(sel.courses.count)", on: Set(sel.courses) == chosen && !chosen.isEmpty) { chosen = Set(sel.courses) }
                    .contextMenu {
                        Button("Supprimer « \(sel.name) »", role: .destructive) {
                            saved.removeAll { $0.id == sel.id }
                            BinderSelections.save(saved, subject)
                        }
                    }
            }
            Rectangle().fill(Color.line).frame(height: 1).uiPadding(.vertical, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(gs, id: \.0.id) { f, list in
                        let n = list.filter { chosen.contains($0.id) }.count
                        HStack(spacing: 8) {
                            Button { if open.contains(f.id) { open.remove(f.id) } else { open.insert(f.id) } } label: {
                                Image(systemName: open.contains(f.id) ? "chevron.down" : "chevron.right")
                                    .uiFont(9.5, weight: .bold).foregroundStyle(.secondary).uiFrame(width: 14, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            Button {
                                if n == list.count { list.forEach { chosen.remove($0.id) } } else { list.forEach { chosen.insert($0.id) } }
                            } label: {
                                HStack(spacing: 8) {
                                    check(n == list.count ? 2 : (n > 0 ? 1 : 0))
                                    Text(f.id == subject ? "Cours de la matière" : f.name).uiFont(13, weight: .semibold).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text("\(list.count)").uiFont(11.5).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                        }
                        .uiPadding(.horizontal, 6)
                        .uiFrame(height: 30)
                        if open.contains(f.id) {
                            ForEach(list) { s in
                                Button { if chosen.contains(s.id) { chosen.remove(s.id) } else { chosen.insert(s.id) } } label: {
                                    HStack(spacing: 8) {
                                        check(chosen.contains(s.id) ? 2 : 0)
                                        Text(s.title).uiFont(12.5).lineLimit(1)
                                        Spacer(minLength: 4)
                                        if s.rewrites.isEmpty {
                                            Text("pas mis au propre").uiFont(10.5).foregroundStyle(.tertiary)
                                        }
                                    }
                                    .uiPadding(.leading, 34).uiPadding(.trailing, 6)
                                    .uiFrame(height: 28)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(PressStyle())
                            }
                        }
                    }
                }
            }
            // hauteur réelle de l'arbre (un ScrollView dans une fenêtre surgissante se réduit sinon à quelques lignes)
            .uiFrame(height: min(treeHeight(gs), 460))
            Rectangle().fill(Color.line).frame(height: 1).uiPadding(.vertical, 8)
            HStack(spacing: 6) {
                if naming {
                    TextField("Nom (ex. Partiel · CM + TD)", text: $name).modifier(FieldBox()).onSubmit(saveSelection)
                    Button("Enregistrer", action: saveSelection).buttonStyle(OutlineButton(compact: true))
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || chosen.isEmpty)
                } else {
                    Button("Enregistrer la sélection…") { name = ""; naming = true }
                        .buttonStyle(OutlineButton(compact: true)).disabled(chosen.isEmpty)
                    Spacer()
                    Button("OK") { onDone() }.buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .uiPadding(12)
        .uiFrame(width: 360)
        .onAppear {
            saved = BinderSelections.all(subject)
            // petits classeurs : tout est déplié d'emblée ; sinon, les sous-dossiers qui ont des cours cochés
            let gs = Binder.groups(subject, library: library)
            if gs.reduce(0, { $0 + $1.1.count }) <= 14 { open = Set(gs.map(\.0.id)) }
            else { open = Set(gs.filter { g in g.1.contains { chosen.contains($0.id) } && !g.1.allSatisfy { chosen.contains($0.id) } }.map(\.0.id)) }
        }
    }

    private func treeHeight(_ gs: [(Subject, [Session])]) -> CGFloat {
        gs.reduce(CGFloat(0)) { h, g in h + 30 + (open.contains(g.0.id) ? CGFloat(g.1.count) * 28 : 0) } + 2
    }

    private func saveSelection() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !chosen.isEmpty else { return }
        saved.append(BinderSelection(name: n, courses: Array(chosen)))
        BinderSelections.save(saved, subject)
        naming = false
    }

    private func pick(_ title: String, _ count: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).uiFont(13, weight: on ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 4)
                Text(count).uiFont(11.5).foregroundStyle(.secondary)
            }
            .uiPadding(.horizontal, 10)
            .uiFrame(height: 30)
            .background(on ? Color.primary.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    /// 0 vide, 1 en partie, 2 coché
    private func check(_ v: Int) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(v > 0 ? Color.primary : Color.clear)
            RoundedRectangle(cornerRadius: 4).stroke(v > 0 ? Color.primary : Color.secondary.opacity(0.5), lineWidth: 1.3)
            if v == 2 { Image(systemName: "checkmark").uiFont(8.5, weight: .bold).foregroundStyle(Color.page) }
            if v == 1 { Rectangle().fill(Color.page).uiFrame(width: 7, height: 1.6) }
        }
        .uiFrame(width: 14, height: 14)
    }
}

/// Le classeur d'une matière (propositions 171 et 175) : en-tête comme la page d'un cours ;
/// « Mise en page » rassemble les sous-dossiers en parties ; « Réviser » sur ce qu'on choisit.
struct BinderView: View {
    let subject: UUID
    let kind: String
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.textSize) private var textSize = 1
    @Environment(\.uiScale) private var uiScale
    @State private var copied = false
    @State private var section = 0
    @State private var part: UUID?
    @State private var studyWeb: StudyWebTarget?

    var body: some View {
        let gs = Binder.groups(subject, library: library)
        let all = gs.flatMap(\.1)
        let done = all.filter { !$0.rewrites.isEmpty }.count
        let root = library.subject(subject)
        let color = Color(hex: library.color(of: subject) ?? "#57534e")
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(color).uiFrame(width: 3, height: 12)
                    Text("\(root?.name ?? "Matière") · \(all.count) cours · \(done) mis au propre")
                        .uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                }
                .uiPadding(.top, 22)
                Text("Classeur").uiFont(26, weight: .bold).uiPadding(.top, 4).uiPadding(.bottom, 12)
                HStack(spacing: 8) {
                    // réviser se fait dans l'onglet Réviser du menu : le classeur sert à lire et exporter
                    Spacer(minLength: 8)
                    if section == 0 {
                        let parts = gs.filter { $0.0.id != subject }
                        if !parts.isEmpty {
                            ToolMenu(icon: "rectangle.split.3x1", title: "Partie : " + (gs.first { $0.0.id == part }.map { $0.0.name } ?? "Tout")) {
                                Button((part == nil ? "✓ " : "") + "Tout, à la suite") { part = nil }
                                Divider()
                                ForEach(gs, id: \.0.id) { f, list in
                                    Button((part == f.id ? "✓ " : "") + (f.id == subject ? "Cours de la matière" : f.name) + " (\(list.count))") { part = f.id }
                                }
                            }
                            .fixedSize()
                        }
                        Button {
                            let doc = document(gs)
                            RichText.put(doc, plain: doc.string)
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { copied = false } }
                        } label: { Text(copied ? "Copié ✓" : "Copier pour Word") }
                        .buttonStyle(OutlineButton(compact: true))
                        .disabled(done == 0)
                        ToolMenu(title: "Exporter") { Button("Markdown (.md)…") { export(gs) } }
                            .fixedSize()
                    }
                }
                .uiPadding(.bottom, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }

                if section == 1 {
                    Group {
                        if let w = studyWeb {
                            AIWebPane(site: w.site, prompt: w.prompt, sessionID: nil, topInset: 10, onKeep: { text in
                                state.saveStudyWeb(quiz: w.quiz, text: text, sessions: w.sessions, binder: (subject, kind), site: w.site,
                                                   bothWays: StudyProfiles.active().prefs.bothWays)
                            }) {
                                withAnimation(.easeInOut(duration: 0.25)) { studyWeb = nil }
                            }
                            .uiFrame(height: 640)
                            .background(Color.page)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
                        } else {
                            StudyView(scope: .binder(subject, kind), web: $studyWeb)
                        }
                    }
                    .uiPadding(.top, 14)
                    .uiPadding(.bottom, 28)
                } else {
                    let shown = part.map { p in gs.filter { $0.0.id == p } } ?? gs
                    let missing = shown.flatMap(\.1).filter { $0.rewrites.isEmpty }
                    if !missing.isEmpty { missingBanner(missing).uiPadding(.top, 12) }
                    let parts = shown.filter { !Binder.markdown($0.1).isEmpty }
                    if parts.isEmpty {
                        Text("Aucun cours n'est encore mis au propre ici.")
                            .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.vertical, 20)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(parts, id: \.0.id) { f, list in
                                if gs.count > 1 {
                                    HStack(spacing: 8) {
                                        Text((f.id == subject ? "Cours de la matière" : f.name).uppercased())
                                            .uiFont(11, weight: .bold).tracking(0.6).foregroundStyle(Color.gray)
                                        Text("\(list.count) cours").uiFont(11).foregroundStyle(Color.gray.opacity(0.7))
                                        Rectangle().fill(Color.gray.opacity(0.25)).frame(height: 1)
                                    }
                                    .uiPadding(.horizontal, 28)
                                    .uiPadding(.top, 20)
                                }
                                RichTextBlock(markdown: Binder.markdown(list), size: TextSize.body(textSize) * uiScale)
                            }
                        }
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
                        .environment(\.colorScheme, .light)
                        .uiPadding(.top, 12)
                        .uiPadding(.bottom, 28)
                    }
                }
            }
            .uiMaxWidth(720)
            .uiPadding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }

    /// Ce qui part dans Word : la partie choisie, ou toutes, chacune annoncée par son nom.
    private func document(_ gs: [(Subject, [Session])]) -> NSAttributedString {
        let shown = part.map { p in gs.filter { $0.0.id == p } } ?? gs
        let md = shown.compactMap { f, list -> String? in
            let t = Binder.markdown(list)
            guard !t.isEmpty else { return nil }
            return (gs.count > 1 && part == nil ? "**\((f.id == subject ? "Cours de la matière" : f.name).uppercased())**\n\n" : "") + t
        }.joined(separator: "\n\n")
        return RichText.attributed(md)
    }

    private func missingBanner(_ missing: [Session]) -> some View {
        HStack(spacing: 10) {
            Circle().fill(Color.orange).uiFrame(width: 7, height: 7)
            Text(missing.count == 1
                 ? "« \(missing[0].title) » n'est pas encore mis au propre : il manque à la suite."
                 : "\(missing.count) cours ne sont pas encore mis au propre : ils manquent à la suite.")
                .uiFont(12.5).lineLimit(2)
            Spacer(minLength: 8)
            if missing.count == 1 {
                Button("Mettre au propre") { state.askRewrite([missing[0].id], label: missing[0].title) }
                    .buttonStyle(OutlineButton(compact: true))
            } else {
                ToolMenu(title: "Mettre au propre") {
                    Button("Les \(missing.count) cours") { state.askRewrite(missing.map(\.id), label: "\(missing.count) cours") }
                    Divider()
                    ForEach(missing) { s in
                        Button("\(Fmt.dayShort.string(from: s.when)) · \(s.title)") { state.askRewrite([s.id], label: s.title) }
                    }
                }
                .fixedSize()
            }
        }
        .uiPadding(.horizontal, 12)
        .uiFrame(height: 44)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.orange.opacity(0.3)))
    }

    private func export(_ gs: [(Subject, [Session])]) {
        let name = library.root(of: subject)?.name ?? "Classeur"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name) – Classeur.md".replacingOccurrences(of: "/", with: "-")
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let shown = part.map { p in gs.filter { $0.0.id == p } } ?? gs
        let text = shown.compactMap { f, list -> String? in
            let t = Binder.markdown(list)
            return t.isEmpty ? nil : (gs.count > 1 ? "## \(f.id == subject ? "Cours de la matière" : f.name)\n\n" : "") + t
        }.joined(separator: "\n\n")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}
