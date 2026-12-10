import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Classeur : toutes les séances d'un même type (CM, TD…) d'une matière, mises en page, à la suite.
enum Binder {
    /// Les cours de la matière (sous-dossiers compris) de ce type, du plus ancien au plus récent.
    @MainActor static func sessions(_ subject: UUID, _ kind: String, library: LibraryStore) -> [Session] {
        let ids = Set([subject] + library.descendants(of: subject).map(\.id))
        return library.sessions
            .filter { $0.subjectID.map(ids.contains) == true && !$0.needsFiling && ($0.kind ?? "CM") == kind }
            .sorted { $0.when < $1.when }
    }

    /// Les types présents dans la matière qui ont au moins une mise en page, dans l'ordre des réglages.
    @MainActor static func kinds(_ subject: UUID, library: LibraryStore) -> [String] {
        let ids = Set([subject] + library.descendants(of: subject).map(\.id))
        let used = Set(library.sessions.filter { $0.subjectID.map(ids.contains) == true && !$0.needsFiling && !$0.rewrites.isEmpty }
            .map { $0.kind ?? "CM" })
        let ordered = Kinds.all.filter(used.contains)
        return ordered + used.subtracting(ordered).sorted()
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

/// Le classeur ouvert : les séances à la suite, sur une page blanche ; celles pas encore mises en page ont leur bouton.
struct BinderView: View {
    let subject: UUID
    let kind: String
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.textSize) private var textSize = 1
    @Environment(\.uiScale) private var uiScale
    @State private var copied = false
    @State private var section = "Mise en page"
    @State private var studyWeb: StudyWebTarget?

    var body: some View {
        let list = Binder.sessions(subject, kind, library: library)
        let name = library.root(of: subject)?.name ?? library.subjects.first { $0.id == subject }?.name ?? "Matière"
        let color = Color(hex: library.color(of: subject) ?? "#57534e")
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(color).uiFrame(width: 3, height: 12)
                    Text("Mes cours › \(name)").uiFont(12.5).foregroundStyle(.secondary)
                }
                .uiPadding(.top, 22)
                Text("Classeur \(kind)").uiFont(26, weight: .bold).uiPadding(.top, 4)
                HStack(spacing: 8) {
                    let done = list.filter { !$0.rewrites.isEmpty }.count
                    Segments(options: ["Mise en page", "Réviser"], selection: $section)
                    Text("\(list.count) cours à la suite" + (done < list.count ? " · \(done) mis en page" : ""))
                        .uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if section == "Réviser" { EmptyView() } else {
                    Button {
                        let doc = Binder.document(list)
                        RichText.put(doc, plain: doc.string)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { copied = false } }
                    } label: { Text(copied ? "Copié ✓" : "Copier tout pour Word") }
                    .buttonStyle(OutlineButton(compact: true))
                    .disabled(done == 0)
                    ToolMenu(title: "Exporter") {
                        Button("Markdown (.md)…") { export(list) }
                    }
                    }
                }
                .uiPadding(.top, 10)
                .uiPadding(.bottom, 14)

                if section == "Réviser" {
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
                        .uiPadding(.bottom, 28)
                    } else {
                        StudyView(scope: .binder(subject, kind), web: $studyWeb).uiPadding(.bottom, 28)
                    }
                } else {
                    // proposition 149 : un seul document ; les cours pas encore mis en page sont signalés au-dessus
                    let missing = list.filter { $0.rewrites.isEmpty }
                    if !missing.isEmpty { missingBanner(missing) }
                    let text = Binder.markdown(list)
                    if text.isEmpty {
                        Text("Aucun cours de ce classeur n'est encore mis en page.")
                            .uiFont(12.5).foregroundStyle(.secondary).uiPadding(.vertical, 20)
                    } else {
                        RichTextBlock(markdown: text, size: TextSize.body(textSize) * uiScale)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
                            .uiPadding(.bottom, 28)
                    }
                }
            }
            .uiMaxWidth(720)
            .uiPadding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
    }

    /// « Le cours du 8 déc. n'est pas encore mis en page : il manque à la suite. »
    private func missingBanner(_ missing: [Session]) -> some View {
        HStack(spacing: 10) {
            Circle().fill(Color.orange).uiFrame(width: 7, height: 7)
            Text(missing.count == 1
                 ? "Le cours du \(Fmt.dayShort.string(from: missing[0].when)) n'est pas encore mis en page : il manque à la suite."
                 : "\(missing.count) cours ne sont pas encore mis en page : ils manquent à la suite.")
                .uiFont(12.5).lineLimit(2)
            Spacer(minLength: 8)
            if missing.count == 1 {
                Button("Mettre en page") { state.askRewrite([missing[0].id], label: missing[0].title) }
                    .buttonStyle(OutlineButton(compact: true))
            } else {
                ToolMenu(title: "Mettre en page") {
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
        .uiPadding(.bottom, 12)
    }

    @ViewBuilder private func seance(_ s: Session, index: Int) -> some View {
        Button { state.go(.course(s.id)) } label: {
            HStack(spacing: 6) {
                Text(Binder.heading(s, index: index).uppercased())
                    .uiFont(10.5, weight: .bold).foregroundStyle(Color.gray).lineLimit(1)
                Image(systemName: "arrow.up.right").uiFont(9, weight: .bold).foregroundStyle(Color.gray.opacity(0.7))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Ouvrir ce cours")
        .uiPadding(.horizontal, 28)
        .uiPadding(.top, index == 1 ? 20 : 26)
        if let r = s.rewrites.last {
            RichTextBlock(markdown: r.text, size: TextSize.body(textSize) * uiScale)
        } else {
            HStack(spacing: 8) {
                Text("Pas encore mise en page").uiFont(12.5).foregroundStyle(Color.gray)
                Spacer()
                Button("Mettre en page") { state.askRewrite([s.id], label: s.title) }
                    .buttonStyle(OutlineButton(compact: true))
            }
            .uiPadding(.horizontal, 12)
            .uiPadding(.vertical, 10)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .uiPadding(.horizontal, 28)
            .uiPadding(.top, 8)
            .uiPadding(.bottom, 12)
        }
    }

    private func export(_ list: [Session]) {
        let name = library.root(of: subject)?.name ?? "Classeur"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name) – Classeur \(kind).md".replacingOccurrences(of: "/", with: "-")
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Binder.markdown(list).write(to: url, atomically: true, encoding: .utf8)
    }
}
