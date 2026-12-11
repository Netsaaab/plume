import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fenêtre de l'IA : mise en page (condensé → détaillé, ou libre), et IA à utiliser.
struct RewriteSheet: View {
    let target: RewriteTarget
    /// Dans la fenêtre « Mise au propre » : pas d'en-tête ni d'Annuler ; le site de l'IA s'ouvre à côté.
    var embedded = false
    var onWeb: ((FreeChat, String) -> Void)? = nil
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage("ai.lastChoice") private var choice = AIStyle.detailed.rawValue
    @AppStorage("ai.customPrompt") private var custom = ""
    @AppStorage("ai.engine") private var engineRaw = ""
    @AppStorage("ai.freeChat") private var siteRaw = FreeChat.gemini.rawValue
    @State private var webStep = false
    @State private var webMessage: String?
    @State private var configuring: AIProvider?
    @AppStorage("ai.continuePlan") private var continuePlan = true

    /// Cours précédent du même dossier, déjà mis au propre (pour un seul cours).
    private var previous: (title: String, plan: String)? {
        guard target.sessionIDs.count == 1, let id = target.sessionIDs.first else { return nil }
        return state.previousLayout(for: id)
    }
    @State private var lastConfigured: AIProvider?

    private func engineLabel(_ p: AIProvider) -> String {
        p == .apple || p.model.isEmpty ? p.label : "\(p.label) · \(p.model)"
    }

    private var style: AIStyle? {
        let s = AIStyle(rawValue: choice)
        return s == .structured ? .detailed : s
    }
    private var site: FreeChat { FreeChat(rawValue: siteRaw) ?? .gemini }
    /// « web » : compte gratuit dans le navigateur ; sinon une IA prête.
    private var engine: String {
        if engineRaw == "web" { return "web" }
        if let p = AIProvider(rawValue: engineRaw), p.isReady { return p.rawValue }
        return AIProvider.preferred?.rawValue ?? "web"
    }
    private var provider: AIProvider? { AIProvider(rawValue: engine) }
    private var webAllowed: Bool { target.sessionIDs.count == 1 }

    var body: some View {
        if embedded {
            chooser
                .uiPadding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                header
                if webStep { webSteps } else { chooser }
            }
            .uiPadding(24)
            .uiFrame(width: 640)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").uiFont(18)
                .uiFrame(width: 40, height: 40).background(Color.soft, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("Mise au propre").uiFont(19, weight: .bold)
                Text(target.label).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func tile(_ id: String, icon: String, title: String, subtitle: String) -> some View {
        Button { choice = id } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: icon)
                    Text(title).uiFont(13.5, weight: .semibold)
                    Spacer()
                    if choice == id { Image(systemName: "checkmark.circle.fill") }
                }
                Text(subtitle).uiFont(11.5).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
            }
            .uiPadding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(choice == id ? Color.soft : Color.page, in: RoundedRectangle(cornerRadius: 12))
            .hoverFill(RoundedRectangle(cornerRadius: 12), choice == id ? 0 : 0.05)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(choice == id ? Color.primary : Color.line, lineWidth: choice == id ? 1.5 : 1))
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: choice)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Mise au propre").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
            VStack(spacing: 8) {
                ForEach(AIStyle.choices) { s in tile(s.rawValue, icon: s.icon, title: s.title, subtitle: s.subtitle) }
            }
            .onAppear { if choice == AIStyle.structured.rawValue { choice = AIStyle.detailed.rawValue } }
            if style == .custom {
                TextEditor(text: $custom)
                    .uiFont(13)
                    .uiHeight(90)
                    .uiPadding(6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                    .overlay(alignment: .topLeading) {
                        if custom.isEmpty {
                            Text("ex. « Fais-en un tableau des arrêts cités avec leur apport »…")
                                .uiFont(13).foregroundStyle(.secondary).uiPadding(11).allowsHitTesting(false)
                        }
                    }
            }
            if let p = previous {
                Toggle(isOn: $continuePlan) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Reprendre à la suite du cours précédent").uiFont(13, weight: .medium)
                        Text("L'IA continue le plan de « \(p.title) » (numérotation, parties) si le cours en est la suite.")
                            .uiFont(11.5).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .toggleStyle(.checkbox)
            }
            HStack(spacing: 10) {
                Text("IA").uiFont(12.5).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                // toutes les IA : prêtes, avec ton compte, et celles à configurer (clé gratuite ou payante)
                Menu {
                    if !AIProvider.ready.isEmpty {
                        Section("Prêtes") {
                            ForEach(AIProvider.ready) { p in
                                Button((engine == p.rawValue ? "✓ " : "") + engineLabel(p)) { engineRaw = p.rawValue }
                            }
                        }
                    }
                    if webAllowed {
                        Section("Avec ton compte, gratuit ou avec abonnement") {
                            Button((engine == "web" ? "✓ " : "") + "ChatGPT, Claude, Gemini, Le Chat, Perplexity…") { engineRaw = "web" }
                        }
                    }
                    let todo = AIProvider.allCases.filter { !$0.isReady && $0 != .apple }
                    if !todo.isEmpty {
                        Section("À configurer") {
                            ForEach(todo) { p in
                                Button("\(p.label) (\(p.isPrivate ? "sur ce Mac" : p.freeNote != nil ? "clé gratuite" : "clé payante"))…") { configuring = p }
                            }
                        }
                    }
                } label: {
                    Text(engine == "web" ? "Mon compte (gratuit ou abonnement)" : provider.map(engineLabel) ?? "Choisir une IA")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .uiPadding(.horizontal, 10)
                .uiHeight(28)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                Spacer(minLength: 0)
            }
            .sheet(item: $configuring, onDismiss: {
                if let p = lastConfigured, p.isReady { engineRaw = p.rawValue }
            }) { p in
                AIProviderSheet(provider: p).onAppear { lastConfigured = p }
            }
            engineNote
            HStack {
                Spacer()
                if !embedded {
                    Button("Annuler") { state.rewriteTarget = nil }.buttonStyle(OutlineButton())
                }
                Button(engine == "web" ? (embedded ? "Ouvrir \(site.name)" : "Préparer dans \(site.name)") : "Mettre au propre") { go() }
                    .buttonStyle(PrimaryButton(compact: embedded))
                    .keyboardShortcut(.defaultAction)
                    .disabled((engine == "web" && !webAllowed) || (style == .custom && custom.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
    }

    @ViewBuilder private var engineNote: some View {
        if engine == "web" {
            HStack(spacing: 10) {
                Text("Service").uiFont(12.5).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                Picker("", selection: $siteRaw) {
                    ForEach(FreeChat.allCases) { Text($0.name).tag($0.rawValue) }
                }
                .labelsHidden().fixedSize()
                Spacer(minLength: 0)
            }
            Text(embedded
                 ? "\(site.name) s'ouvre à droite, dans cette fenêtre, avec le cours et la consigne déjà copiés : colle (⌘V), envoie, puis copie la réponse pour la coller dans ton cours. Sans clé : ton compte, gratuit ou avec abonnement, sert directement."
                 : "Plume copie la consigne et le cours, et ouvre \(site.name) dans ton navigateur : tu colles, tu envoies, puis tu rapportes la réponse ici. Sans clé : ton compte, gratuit ou avec abonnement, sert directement.")
                .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let len = webPromptLength, len > site.comfortable {
                Label("Ce cours est long : la version gratuite de \(site.name) risque de le refuser. Gemini accepte les cours les plus longs.",
                      systemImage: "exclamationmark.triangle")
                    .uiFont(12).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Label("Le texte du cours sera envoyé à \(site.name).", systemImage: "exclamationmark.triangle")
                .uiFont(12).foregroundStyle(.orange)
        } else if let p = provider {
            Label(p.isPrivate ? "Tout reste sur ton Mac : rien n'est envoyé sur internet."
                  : "Le texte du cours sera envoyé à \(p.short)\(p.freeTierUsesData ? " (avec l'offre gratuite, il peut servir à améliorer ses modèles)" : "").",
                  systemImage: p.isPrivate ? "lock" : "exclamationmark.triangle")
                .uiFont(12.5)
                .foregroundStyle(p.isPrivate ? Color.secondary : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            if p == .apple {
                Text("L'IA d'Apple lit le cours passage par passage, en fait le plan, puis le rédige partie par partie : comptez quelques minutes pour un long cours.")
                    .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var webPromptLength: Int? {
        guard let id = target.sessionIDs.first, let s = library.session(id) else { return nil }
        return s.segments.reduce(0) { $0 + $1.text.count + 1 } + 800
    }

    private func webPrompt() -> String? {
        guard let id = target.sessionIDs.first, let s = library.session(id) else { return nil }
        let text = s.segments.map(\.text).joined(separator: " ")
        return FreeChat.rewritePrompt(style: style ?? .detailed, custom: custom, text: text, title: s.title,
                                      previousPlan: continuePlan ? previous?.plan : nil)
    }

    private func copyAndOpen() {
        guard let p = webPrompt() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(p, forType: .string)
        NSWorkspace.shared.open(site.url)
    }

    private func go() {
        if engine == "web", embedded, let p = webPrompt() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(p, forType: .string)
            onWeb?(site, p)
            return
        }
        if engine == "web" {
            copyAndOpen()
            webMessage = nil
            webStep = true
            return
        }
        guard let p = provider else { return }
        UserDefaults.standard.set(p.rawValue, forKey: "ai.provider")
        state.startRewrite(target.sessionIDs, style: style ?? .detailed, custom: custom, provider: p, continuePlan: continuePlan)
        if embedded { onWeb?(site, "") } else { state.rewriteTarget = nil }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").uiFont(12, weight: .bold)
                .uiFrame(width: 22, height: 22).background(Color.soft, in: Circle())
            Text(text).uiFont(13.5).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var webSteps: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\((style ?? .detailed).title) avec \(site.name)").uiFont(15, weight: .semibold)
            step(1, "La consigne et le cours sont copiés. Dans \(site.name), qui vient de s'ouvrir, colle-les dans la conversation (⌘V) et envoie.")
            step(2, "Quand la réponse est terminée, clique sur le bouton « Copier » sous la réponse.")
            step(3, "Reviens ici et clique sur « Coller la réponse ».")
            if let webMessage {
                Label(webMessage, systemImage: "exclamationmark.circle")
                    .uiFont(12.5).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Recopier le cours") { copyAndOpen() }.buttonStyle(OutlineButton(compact: true))
                Button("Retour") { webStep = false }.buttonStyle(.link).uiFont(12.5)
                Spacer()
                Button("Annuler") { state.rewriteTarget = nil }.buttonStyle(OutlineButton())
                Button("Coller la réponse") {
                    guard let id = target.sessionIDs.first else { return }
                    let text = NSPasteboard.general.string(forType: .string) ?? ""
                    if let err = state.saveWebResult(id, choice: choice, custom: custom, site: site, text: text) {
                        webMessage = err
                    } else {
                        state.rewriteTarget = nil
                        state.courseTabRequest = 1
                        state.go(.course(id))
                    }
                }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Bouton « Mise au propre ».
struct RewriteButton: View {
    let ids: [UUID]
    let label: String
    var compact = true
    @EnvironmentObject var state: AppState
    var body: some View {
        Button { state.askRewrite(ids, label: label) } label: {
            Label { Text("Mise au propre") } icon: { Image(systemName: "sparkles").foregroundStyle(.purple) }
        }
        .buttonStyle(OutlineButton(compact: compact))
        .help("Remettre le cours en forme avec une IA, du plus condensé au plus détaillé")
    }
}

/// Onglet « Mise en page » d'un cours : versions, lecture, copie, export.
struct RewritePanel: View {
    let session: Session
    /// Recherche ouverte (⌘F dans l'onglet).
    var searching: Binding<Bool> = .constant(false)
    /// Dans la page du cours : la mise en page s'affiche en entier et c'est la page qui défile.
    var pageScroll = false
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.textSize) private var textSize = 1
    /// Échelle de l'interface (plein écran, grande fenêtre) : le texte de la mise en page suit.
    @Environment(\.uiScale) private var uiScale
    @State private var selected: UUID?
    @State private var confirmDelete = false
    @State private var copied = false
    @State private var find = ""
    @State private var findIndex = 0
    @State private var localSearch = false

    private var isSearching: Bool { searching.wrappedValue || localSearch }

    /// Un quiz demande de montrer un passage : la recherche s'ouvre dessus.
    private func takeLayoutFind() {
        guard let f = state.layoutFind, !f.isEmpty else { return }
        state.layoutFind = nil
        // les premiers mots suffisent pour retrouver l'endroit
        find = f.split(separator: " ").prefix(6).joined(separator: " ")
        findIndex = 0
        localSearch = true
    }
    private func closeSearch() { find = ""; findIndex = 0; localSearch = false; searching.wrappedValue = false }

    private func foundCount(_ c: Rewrite) -> Int {
        find.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : RichText.ranges(of: find, in: RichText.attributed(c.text).string).count
    }

    @ViewBuilder private func searchBar(_ c: Rewrite) -> some View {
        if isSearching {
            let n = foundCount(c)
            SearchField(prompt: "Chercher dans la mise au propre", text: $find, autofocus: true)
                .uiFrame(width: 200)
                .onSubmit { if n > 0 { findIndex = (findIndex + 1) % n } }
                .onExitCommand { closeSearch() }
                .onChange(of: find) { _, _ in findIndex = 0 }
            if !find.trimmingCharacters(in: .whitespaces).isEmpty {
                HStack(spacing: 2) {
                    Text(n == 0 ? "0" : "\(min(findIndex, n - 1) + 1) / \(n)")
                        .font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                        .uiPadding(.horizontal, 4)
                    Button { if n > 0 { findIndex = (findIndex - 1 + n) % n } } label: { Image(systemName: "chevron.up").uiFrame(width: 22, height: 28) }
                        .buttonStyle(PressStyle()).disabled(n == 0).help("Passage précédent (⇧↩)")
                        .keyboardShortcut(.return, modifiers: [.shift])
                    Button { if n > 0 { findIndex = (findIndex + 1) % n } } label: { Image(systemName: "chevron.down").uiFrame(width: 22, height: 28) }
                        .buttonStyle(PressStyle()).disabled(n == 0).help("Passage suivant (↩)")
                }
                .uiFont(11.5, weight: .semibold)
            }
            Button { closeSearch() } label: { Image(systemName: "xmark").uiFont(10.5, weight: .semibold).foregroundStyle(.secondary).uiFrame(width: 22, height: 28) }
                .buttonStyle(PressStyle()).help("Fermer la recherche (Échap)")
        } else {
            IconTool(symbol: "magnifyingglass", help: "Chercher dans la mise au propre (⌘F)") { localSearch = true }
        }
    }

    private var current: Rewrite? {
        session.rewrites.first { $0.id == selected } ?? session.rewrites.last
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if session.rewrites.count > 1 {
                    ToolMenu(title: current?.label ?? "Version") {
                        ForEach(session.rewrites.reversed()) { r in Button(r.label) { selected = r.id } }
                    }
                } else if let c = current {
                    Text(c.label).uiFont(12.5).foregroundStyle(.secondary)
                }
                if state.rewritingIDs.contains(session.id), let st = state.rewriteStatus {
                    ProgressView().controlSize(.small)
                    Text(st).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if let c = current {
                    searchBar(c)
                    Button {
                        RichText.copy(c.text)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { copied = false } }
                    } label: {
                        Text(copied ? "Copié ✓" : "Copier")
                    }
                    .buttonStyle(OutlineButton(compact: true))
                    .help("Copier la mise au propre avec sa mise en forme (titres, listes, gras), pour la coller à la suite de ton cours dans Word, Pages, Google Docs ou Notes")
                    ToolMenu(title: "Exporter") {
                        Button("Markdown (.md)…") { export(c, ext: "md") }
                        Button("Texte (.txt)…") { export(c, ext: "txt") }
                    }
                    DeleteIcon { confirmDelete = true }
                }
            }
            .uiPadding(.horizontal, 16)
            .uiPadding(.vertical, 10)
            if let c = current {
                // un seul bloc de texte : on peut sélectionner plusieurs paragraphes et les copier
                if pageScroll {
                    RichTextBlock(markdown: c.text, size: TextSize.body(textSize) * uiScale,
                                  find: isSearching ? find.trimmingCharacters(in: .whitespaces) : "", findIndex: findIndex)
                } else {
                    SelectableRichText(markdown: c.text, size: TextSize.body(textSize) * uiScale, maxWidth: 720 * uiScale,
                                       find: isSearching ? find.trimmingCharacters(in: .whitespaces) : "", findIndex: findIndex)
                }
            } else if pageScroll {
                emptyState.uiPadding(.bottom, 60)
            } else {
            ScrollView {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles").uiFont(26).foregroundStyle(.secondary)
                        Text(state.rewritingIDs.contains(session.id) ? "Mise au propre en cours…" : "Ce cours n'est pas encore mis au propre.")
                            .uiFont(15, weight: .semibold)
                        Text("Choisis la consigne et l'IA dans la barre au-dessus.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .uiPadding(.top, 60)
            }
            }
        }
        .onAppear { takeLayoutFind() }
        .onChange(of: state.layoutFind) { _, _ in takeLayoutFind() }
        .confirmationDialog("Supprimer cette mise au propre ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) {
                guard let c = current, var s = library.session(session.id) else { return }
                s.rewrites.removeAll { $0.id == c.id }
                library.save(s)
                selected = nil
            }
        } message: {
            Text("La transcription du cours n'est pas touchée.")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles").uiFont(26).foregroundStyle(.secondary)
            Text(state.rewritingIDs.contains(session.id) ? "Mise au propre en cours…" : "Ce cours n'est pas encore mis au propre.")
                .uiFont(15, weight: .semibold)
            Text("Choisis la consigne et l'IA dans la barre au-dessus.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .uiPadding(.top, 60)
    }

    private func export(_ r: Rewrite, ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(session.title) – \(r.style.title)".replacingOccurrences(of: "/", with: "-") + "." + ext
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? r.text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Affichage simple du Markdown renvoyé par l'IA : titres, listes, citations, gras/italique.
struct MarkdownView: View {
    let text: String
    var size: CGFloat = 16

    private enum Block: Hashable {
        case h(Int, String), bullet(Int, String), numbered(String, String), quote(String), para(String), rule
    }

    private var blocks: [Block] {
        var out: [Block] = []
        var para: [String] = []
        func flush() {
            if !para.isEmpty { out.append(.para(para.joined(separator: " "))) }
            para = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count / 2
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let level = line.prefix { $0 == "#" }.count
                out.append(.h(min(level, 3), line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else if line == "---" || line == "***" || line == "___" {
                flush(); out.append(.rule)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush(); out.append(.bullet(min(indent, 3), String(line.dropFirst(2))))
            } else if let r = line.range(of: #"^\d+[.)]\s"#, options: .regularExpression) {
                flush(); out.append(.numbered(String(line[r]).trimmingCharacters(in: .whitespaces), String(line[r.upperBound...])))
            } else if line.hasPrefix(">") {
                flush(); out.append(.quote(line.dropFirst().trimmingCharacters(in: .whitespaces)))
            } else {
                para.append(line)
            }
        }
        flush()
        return out
    }

    private func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .h(let level, let t):
                    Text(inline(t))
                        .uiFont(level == 1 ? size + 10 : level == 2 ? size + 5 : size + 2, weight: .bold)
                        .padding(.top, level == 1 ? 6 : 8)
                case .bullet(let indent, let t):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(t)).fixedSize(horizontal: false, vertical: true)
                    }
                    .uiFont(size)
                    .padding(.leading, CGFloat(indent) * 18)
                case .numbered(let n, let t):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n).foregroundStyle(.secondary).monospacedDigit()
                        Text(inline(t)).fixedSize(horizontal: false, vertical: true)
                    }
                    .uiFont(size)
                case .quote(let t):
                    Text(inline(t))
                        .font(.system(size: size).italic())
                        .uiPadding(.leading, 12)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.line).uiFrame(width: 3) }
                case .para(let t):
                    Text(inline(t)).uiFont(size).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                case .rule:
                    Divider().uiPadding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Réglages : les IA

struct AISettingsCard: View {
    @State private var editing: AIProvider?
    @State private var refresh = 0
    /// Groupes ouverts (tous fermés au départ).
    @State private var open: Set<String> = []

    var body: some View {
        Card {
            Text("Intelligence artificielle").uiFont(15, weight: .semibold)
            Text("Pour remettre tes cours en forme. Avec l'IA d'Apple ou une IA locale, tout reste sur ce Mac ; avec une IA en ligne, le texte du cours est envoyé à ce service.")
                .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            let _ = refresh
            VStack(alignment: .leading, spacing: 0) {
                group("Sur ce Mac, gratuites et privées", [.apple, .local])
                group("En ligne, avec une clé gratuite", [.gemini, .mistral, .openrouter])
                group("En ligne, avec une clé payante (API)", [.openai, .anthropic, .custom])
                section("Avec ton compte (ChatGPT, Claude…)", summary: "sans clé") {
                    Text("ChatGPT (Plus, Pro), Claude (Pro, Max), Gemini (Advanced), Le Chat, Perplexity, Copilot, DeepSeek : sans clé, ton compte et ton abonnement servent directement. Choisis « Mon compte » dans Mise au propre : le site s'ouvre à côté du cours, avec la consigne et le cours prêts à coller.")
                        .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .uiPadding(.vertical, 6)
                }
            }
        }
        .sheet(item: $editing, onDismiss: { refresh += 1 }) { p in AIProviderSheet(provider: p) }
    }

    /// Un groupe d'IA, replié : son titre et combien sont prêtes ; ouvert : ses IA.
    private func group(_ title: String, _ list: [AIProvider]) -> some View {
        let ready = list.filter(\.isReady).count
        let summary = ready == 0 ? "aucune prête" : (ready == 1 ? "1 prête" : "\(ready) prêtes") + " sur \(list.count)"
        return section(title, summary: summary) {
            ForEach(list) { p in row(p) }
        }
    }

    private func section<C: View>(_ title: String, summary: String, @ViewBuilder _ content: () -> C) -> some View {
        let isOpen = open.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isOpen { open.remove(title) } else { open.insert(title) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .uiFont(10.5, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .uiFrame(width: 12)
                    Text(title).uiFont(13.5)
                    Spacer()
                    Text(summary).uiFont(12).foregroundStyle(.secondary)
                }
                .uiPadding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if isOpen {
                VStack(alignment: .leading, spacing: 0) { content() }
                    .uiPadding(.leading, 20)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    private func row(_ p: AIProvider) -> some View {
        SettingRow(title: p.label, detail: detail(p)) {
            if p.isPrivate { PrivateBadge() }
            else if p.freeNote != nil { FreeBadge() }
            else { PaidBadge() }
            if p.isReady {
                Text("Prête").uiFont(12).foregroundStyle(Color.green)
            }
            if p != .apple {
                Button(p.isReady ? "Modifier" : "Configurer") { editing = p }.buttonStyle(OutlineButton(compact: true))
            }
        }
        .contextMenu {
            if p != .apple { Button("Configurer…") { editing = p } }
        }
    }

    private func detail(_ p: AIProvider) -> String {
        switch p {
        case .apple: return Analyzer.modelAvailable ? "Disponible sur ce Mac" : "Apple Intelligence n'est pas activée sur ce Mac"
        case .local: return p.isReady ? "\(p.baseURL)\(p.model.isEmpty ? "" : " · \(p.model)")" : "Ollama, LM Studio… sur ce Mac"
        default: return p.isReady ? "Modèle : \(p.model)" : (p.freeNote ?? "Avec ta clé d'API (facturée par le service)")
        }
    }
}

struct AIProviderSheet: View {
    let provider: AIProvider
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var url = ""
    @State private var model = ""
    @State private var models: [String] = []
    @State private var busy = false
    @State private var message: String?
    @State private var ok = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(provider.label).uiFont(19, weight: .bold)
            Text(provider.keyHelp).uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if provider.hasURL {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Adresse de l'API").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                    TextField(provider == .local ? "http://localhost:11434/v1 (Ollama) ou http://localhost:1234/v1 (LM Studio)" : "https://…/v1",
                              text: $url).textFieldStyle(.roundedBorder)
                }
            }
            if provider.needsKey {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Clé d'API").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                    SecureField("Colle ta clé ici", text: $key).textFieldStyle(.roundedBorder)
                    Text("Gardée dans le trousseau de ce Mac.").uiFont(11.5).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Modèle").uiFont(12, weight: .semibold).foregroundStyle(.secondary)
                HStack {
                    TextField(provider.defaultModel.isEmpty ? "Nom du modèle" : provider.defaultModel, text: $model).textFieldStyle(.roundedBorder)
                    if !models.isEmpty {
                        Menu("Choisir") { ForEach(models, id: \.self) { m in Button(m) { model = m } } }
                            .menuStyle(.borderlessButton).fixedSize()
                    }
                    Button("Charger la liste") { load() }.buttonStyle(OutlineButton(compact: true)).disabled(busy)
                }
            }
            if !provider.isPrivate {
                Label("Avec cette IA, le texte des cours que tu lui confies est envoyé à \(provider.short)\(provider.freeTierUsesData ? ". Avec l'offre gratuite, il peut servir à améliorer ses modèles." : ".")",
                      systemImage: "exclamationmark.triangle")
                    .uiFont(12).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message).uiFont(12.5).foregroundStyle(ok ? .green : .red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if provider.needsKey || provider == .local {
                    Button("Retirer", role: .destructive) {
                        AIKeys.set(provider, nil)
                        provider.enabled = false
                        if UserDefaults.standard.string(forKey: "ai.provider") == provider.rawValue {
                            UserDefaults.standard.removeObject(forKey: "ai.provider")
                        }
                        dismiss()
                    }
                    .buttonStyle(PressStyle()).foregroundStyle(.red)
                }
                Spacer()
                Button("Tester") { test() }.buttonStyle(OutlineButton()).disabled(busy)
                Button("Enregistrer") {
                    save()
                    dismiss()
                }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
            }
        }
        .uiPadding(24)
        .uiFrame(width: 520)
        .onAppear {
            key = provider.key ?? ""
            url = provider.baseURL
            model = UserDefaults.standard.string(forKey: "ai.\(provider.rawValue).model") ?? ""
            if model.isEmpty { model = provider.defaultModel }
        }
    }

    private func save() {
        if provider.needsKey, key.trimmingCharacters(in: .whitespacesAndNewlines) != (provider.key ?? "") {
            AIKeys.set(provider, key)
        }
        if provider.hasURL { provider.baseURL = url.trimmingCharacters(in: .whitespaces) }
        provider.model = model.trimmingCharacters(in: .whitespaces)
        if provider == .local || provider == .custom { provider.enabled = true }
    }

    private func load() {
        save()
        busy = true
        message = nil
        Task {
            do {
                models = try await AIClient.listModels(provider)
                ok = true
                message = models.isEmpty ? "Aucun modèle trouvé." : "\(models.count) modèles disponibles."
                if model.isEmpty, let first = models.first { model = first }
            } catch {
                ok = false
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func test() {
        save()
        busy = true
        message = "Test en cours…"
        ok = true
        Task {
            do {
                let r = try await AIClient.complete(provider, system: "Réponds en un mot.", user: "Réponds simplement « OK ».", maxTokens: 20)
                ok = true
                message = "Ça marche : « \(r.prefix(40)) »"
            } catch {
                ok = false
                message = error.localizedDescription
            }
            busy = false
        }
    }
}

/// Pastille « Gratuit ».
struct FreeBadge: View {
    var body: some View {
        Text("Gratuit")
            .uiFont(10.5, weight: .semibold)
            .uiPadding(.horizontal, 7).uiHeight(18)
            .foregroundStyle(Color.green)
            .background(Color.green.opacity(0.12), in: Capsule())
    }
}

/// Pastille « Payant ».
struct PaidBadge: View {
    var body: some View {
        Text("Payant")
            .uiFont(10.5, weight: .semibold)
            .uiPadding(.horizontal, 7).uiHeight(18)
            .foregroundStyle(Color.orange)
            .background(Color.orange.opacity(0.12), in: Capsule())
    }
}


/// La mise en page affichée sur toute sa longueur, sans barre de défilement à elle :
/// c'est la page du cours qui défile (en-tête compris). Page blanche, comme dans Word.
struct RichTextBlock: NSViewRepresentable {
    let markdown: String
    @AppStorage(FormatPrefs.key) private var formatJSON = ""
    var size: CGFloat = 16
    var find = ""
    var findIndex = 0

    final class Coordinator { var last = ""; var lastSize: CGFloat = 0; var lastFormat = ""; var lastFind = ""; var lastIndex = -1 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> CopyingTextView {
        let container = NSTextContainer(containerSize: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let tv = CopyingTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 100), textContainer: container)
        tv.maxWidth = .greatestFiniteMagnitude
        tv.appearance = NSAppearance(named: .aqua)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = true
        tv.backgroundColor = .white
        tv.isRichText = true
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.textContainerInset = NSSize(width: 28, height: 22)
        return tv
    }

    func updateNSView(_ tv: CopyingTextView, context: Context) {
        let c = context.coordinator
        var changed = false
        if c.last != markdown || c.lastSize != size || c.lastFormat != formatJSON {
            c.last = markdown
            c.lastSize = size
            c.lastFormat = formatJSON
            tv.markdown = markdown
            tv.textStorage?.setAttributedString(RichText.attributed(markdown, base: size, forScreen: true))
            tv.needsDisplay = true
            changed = true
        }
        if changed || c.lastFind != find || c.lastIndex != findIndex {
            c.lastFind = find
            c.lastIndex = findIndex
            guard let lm = tv.layoutManager, let storage = tv.textStorage else { return }
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
            let found = RichText.ranges(of: find, in: storage.string)
            for (i, r) in found.enumerated() {
                lm.addTemporaryAttribute(.backgroundColor,
                                         value: i == findIndex ? NSColor.systemOrange.withAlphaComponent(0.55) : NSColor.systemYellow.withAlphaComponent(0.45),
                                         forCharacterRange: r)
            }
            if findIndex >= 0, findIndex < found.count {
                let r = found[findIndex]
                DispatchQueue.main.async {
                    // la page du cours défile jusqu'au passage
                    if let tc = tv.textContainer, let lm2 = tv.layoutManager {
                        var rect = lm2.boundingRect(forGlyphRange: lm2.glyphRange(forCharacterRange: r, actualCharacterRange: nil), in: tc)
                        rect = rect.offsetBy(dx: tv.textContainerOrigin.x, dy: tv.textContainerOrigin.y).insetBy(dx: 0, dy: -120)
                        tv.scrollToVisible(rect)
                    }
                    tv.showFindIndicator(for: r)
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView tv: CopyingTextView, context: Context) -> CGSize? {
        let w = max(proposal.width ?? 680, 200)
        guard let text = tv.textStorage else { return nil }
        // hauteur mesurée sur une copie : le texte affiché, lui, suit toujours la largeur réelle de la page
        let inset = tv.textContainerInset
        let storage = NSTextStorage(attributedString: text)
        let lm = NSLayoutManager()
        let tc = NSTextContainer(containerSize: NSSize(width: max(w - inset.width * 2, 50), height: CGFloat.greatestFiniteMagnitude))
        tc.lineFragmentPadding = tv.textContainer?.lineFragmentPadding ?? 5
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: tc)
        let h = lm.usedRect(for: tc).height + inset.height * 2
        return CGSize(width: w, height: ceil(max(h, 120)))
    }
}


/// La mise en page de l'IA, en texte sélectionnable d'un seul tenant (titres, listes, gras) :
/// on sélectionne ce qu'on veut, sur plusieurs paragraphes, et ⌘C le copie avec sa mise en forme.
struct SelectableRichText: NSViewRepresentable {
    let markdown: String
    /// Mise en forme enregistrée : l'affichage se refait quand elle change.
    @AppStorage(FormatPrefs.key) private var formatJSON = ""
    var size: CGFloat = 16
    var maxWidth: CGFloat = 720
    /// Mise en forme à appliquer (aperçu) ; sinon celle enregistrée.
    var format: FormatPrefs? = nil
    /// Recherche : les passages trouvés sont surlignés, le passage n° `findIndex` est montré.
    var find = ""
    var findIndex = 0

    final class Coordinator { var last = ""; var lastSize: CGFloat = 0; var lastFormat = ""; var lastFind = ""; var lastIndex = -1 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        // la mise en page s'affiche toujours sur une page blanche, comme dans Word (lisible aussi en mode sombre)
        scroll.appearance = NSAppearance(named: .aqua)
        scroll.drawsBackground = true
        scroll.backgroundColor = .white
        // texte construit à l'ancienne (TextKit 1) : la recherche et le surlignage temporaire s'en servent,
        // et un texte qui bascule de TextKit 2 à 1 en cours de route peut rester vide ou ne plus défiler
        let size = scroll.contentSize
        let container = NSTextContainer(containerSize: NSSize(width: max(size.width, 100), height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let tv = CopyingTextView(frame: NSRect(origin: .zero, size: size), textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.drawsBackground = true
        tv.backgroundColor = .white
        tv.isRichText = true
        tv.textContainerInset = NSSize(width: 24, height: 18)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.minSize = NSSize(width: 0, height: size.height)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.maxWidth = maxWidth
        scroll.documentView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? CopyingTextView else { return }
        let formatKey = format.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
            ?? (UserDefaults.standard.string(forKey: FormatPrefs.key) ?? "")
        let c = context.coordinator
        var changed = false
        if c.last != markdown || c.lastSize != size || c.lastFormat != formatKey {
            let isNew = c.last != markdown
            c.last = markdown
            c.lastSize = size
            c.lastFormat = formatKey
            tv.markdown = markdown
            tv.textStorage?.setAttributedString(RichText.attributed(markdown, base: size, forScreen: true, format: format))
            if let lm = tv.layoutManager, let tc = tv.textContainer { lm.ensureLayout(for: tc) }
            tv.sizeToFit()
            if isNew { scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView) }
            tv.needsDisplay = true
            changed = true
        }
        if tv.maxWidth != maxWidth {
            tv.maxWidth = maxWidth
            tv.setFrameSize(tv.frame.size)
        }
        if changed || c.lastFind != find || c.lastIndex != findIndex {
            c.lastFind = find
            c.lastIndex = findIndex
            guard let lm = tv.layoutManager, let storage = tv.textStorage else { return }
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
            let found = RichText.ranges(of: find, in: storage.string)
            for (i, r) in found.enumerated() {
                lm.addTemporaryAttribute(.backgroundColor,
                                         value: i == findIndex ? NSColor.systemOrange.withAlphaComponent(0.55) : NSColor.systemYellow.withAlphaComponent(0.45),
                                         forCharacterRange: r)
            }
            if findIndex >= 0, findIndex < found.count {
                tv.scrollRangeToVisible(found[findIndex])
                tv.showFindIndicator(for: found[findIndex])
            }
        }
    }
}

/// Texte en lecture seule : centré avec une largeur de lecture, et copie en texte noir pour un document.
final class CopyingTextView: NSTextView {
    var markdown = ""
    var maxWidth: CGFloat = 720

    // largeur de lecture : marges qui centrent le texte quand la fenêtre est large
    // (réglées quand la taille change, pas pendant la mise en page : sinon le défilement se bloque)
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard maxWidth < .greatestFiniteMagnitude else { return }   // page entière : marges fixes
        let side = max(24, (newSize.width - maxWidth) / 2)
        if abs(textContainerInset.width - side) > 0.5 {
            textContainerInset = NSSize(width: side, height: 18)
            // la hauteur suit la nouvelle largeur du texte (sinon la fin n'est plus atteignable en défilant)
            if let lm = layoutManager, let tc = textContainer { lm.ensureLayout(for: tc) }
            sizeToFit()
        }
    }

    override func copy(_ sender: Any?) {
        let r = selectedRange()
        guard r.length > 0, let storage = textStorage else { return }
        let doc = RichText.attributed(markdown)
        let part = doc.length == storage.length ? doc.attributedSubstring(from: r) : storage.attributedSubstring(from: r)
        RichText.put(part, plain: part.string)
    }
}
