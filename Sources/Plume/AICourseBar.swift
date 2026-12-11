import AppKit
import SwiftUI

/// Le site d'IA ouvert dans l'onglet Mise au propre, avec la consigne et le cours prêts à coller.
struct AIWebTarget: Equatable {
    var site: FreeChat
    var prompt: String
}

/// Onglet Mise au propre d'un cours : dans la barre du cours, la consigne, l'IA et le bouton.
struct AICourseBar: View {
    let session: Session
    @Binding var web: AIWebTarget?
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage("ai.lastChoice") private var choice = AIStyle.detailed.rawValue
    @AppStorage("ai.customPrompt") private var custom = ""
    @AppStorage("ai.engine") private var engineRaw = ""
    @AppStorage("ai.freeChat") private var siteRaw = FreeChat.gemini.rawValue
    @AppStorage("ai.continuePlan") private var continuePlan = true
    @State private var configuring: AIProvider?
    @State private var lastConfigured: AIProvider?
    @State private var formatting = false
    @State private var profiles: [FormatProfile] = []
    @State private var activeProfile: UUID?
    private var subjectID: UUID? { library.root(of: session.subjectID)?.id }

    private var style: AIStyle {
        let s = AIStyle(rawValue: choice) ?? .detailed
        return s == .structured ? .detailed : s
    }
    private var site: FreeChat { FreeChat(rawValue: siteRaw) ?? .gemini }
    private var engine: String {
        if engineRaw == "web" { return "web" }
        if let p = AIProvider(rawValue: engineRaw), p.isReady { return p.rawValue }
        return AIProvider.preferred?.rawValue ?? "web"
    }
    private var provider: AIProvider? { AIProvider(rawValue: engine) }
    private var previous: (title: String, plan: String)? { state.previousLayout(for: session.id) }
    private var running: Bool { state.rewritingIDs.contains(session.id) }

    @State private var open = false
    @State private var enlarge = false
    @State private var naming = false
    @State private var newName = ""
    @State private var saved: [SavedPrompt] = SavedPrompts.all()
    @AppStorage("ai.customName") private var customName = ""
    @Environment(\.uiScale) private var uiScale

    /// Le nom affiché de la consigne : une consigne enregistrée garde son nom.
    private var consigneLabel: String {
        guard style == .custom else { return style.title }
        if let s = saved.first(where: { $0.text == custom }) { return "Consigne libre · \(s.name)" }
        return "Consigne libre"
    }

    var body: some View {
        HStack(spacing: 8) {
            if running {
                ProgressView().controlSize(.small)
            }
            Button { open = true } label: {
                HStack(spacing: 5) { Image(systemName: "plus").uiFont(11, weight: .bold); Text("Mettre au propre…") }
            }
            .buttonStyle(PrimaryButton(compact: true))
            .fixedSize()
            .disabled(running)
            .help("Choisir la consigne, la mise en forme et l'IA, puis mettre ce cours au propre")
            .popover(isPresented: $open, arrowEdge: .bottom) { panel.uiFrame(width: 470).opaquePopover() }
        }
        .sheet(item: $configuring, onDismiss: {
            if let p = lastConfigured, p.isReady { engineRaw = p.rawValue }
        }) { p in
            AIProviderSheet(provider: p).onAppear { lastConfigured = p }
        }
        .sheet(isPresented: $formatting, onDismiss: loadProfiles) { FormatSheet(subject: subjectID) }
        .sheet(isPresented: $enlarge) { BigPromptSheet() }
        .alert("Enregistrer la consigne", isPresented: $naming) {
            TextField("Nom (ex. Condensation · droit)", text: $newName)
            Button("Enregistrer") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                SavedPrompts.add(name: n, text: custom)
                saved = SavedPrompts.all()
            }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Elle restera dans « Mes consignes », pour la retrouver dans le menu.") }
        .onAppear {
            if choice == AIStyle.structured.rawValue { choice = AIStyle.detailed.rawValue }
            // la matière a son profil : on le reprend
            if let p = FormatProfiles.forSubject(subjectID), p != FormatProfiles.activeID { FormatProfiles.activate(p) }
            loadProfiles()
            if Demo.page == "polish" {
                choice = AIStyle.custom.rawValue
                custom = "Tu es un assistant spécialisé dans la condensation de cours de droit pour la révision.\n\nTÂCHE\nRéduis le cours en un texte nettement plus court et parfaitement intelligible : change les phrases, réorganise les idées, supprime les redites.\n\nFORME\nGarde le plan du cours (I, A, 1…). Mets en gras les notions clés et les arrêts. Termine par un encadré « À retenir » de cinq lignes au plus."
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { open = true }
            }
        }
    }

    /// La petite fenêtre (proposition 214) : consigne, mise en forme, IA ; une consigne libre s'y lit en entier.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Mettre au propre").uiFont(14, weight: .bold).uiPadding(.bottom, 8)
            Menu {
                Section("Proposées") {
                    ForEach(AIStyle.choices.filter { $0 != .custom }) { st in
                        Button((style == st ? "✓ " : "") + st.title) { choice = st.rawValue }
                    }
                }
                Section("Mes consignes") {
                    ForEach(saved) { sp in
                        Button((style == .custom && custom == sp.text ? "✓ " : "") + sp.name) { choice = AIStyle.custom.rawValue; custom = sp.text }
                    }
                    Button("Nouvelle consigne libre") { choice = AIStyle.custom.rawValue; custom = "" }
                }
                if !saved.isEmpty {
                    Menu("Supprimer une consigne") {
                        ForEach(saved) { sp in Button(sp.name) { SavedPrompts.remove(sp.id); saved = SavedPrompts.all() } }
                    }
                }
            } label: { row("Consigne", consigneLabel) }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            .help(style.subtitle)
            Menu {
                ForEach(profiles) { p in
                    Button((p.id == activeProfile ? "✓ " : "") + p.name) {
                        FormatProfiles.activate(p.id, forSubject: subjectID)
                        activeProfile = p.id
                    }
                }
                Divider()
                Button("Modifier la mise en forme…") { open = false; formatting = true }
            } label: { row("Mise en forme", profiles.first { $0.id == activeProfile }?.name ?? "Par défaut") }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            .help("Surligner, encadrer, couleurs, plan, police")
            Menu {
                if !AIProvider.ready.isEmpty {
                    Section("Prêtes") {
                        ForEach(AIProvider.ready) { p in
                            Button((engine == p.rawValue ? "✓ " : "") + label(p)) { engineRaw = p.rawValue; web = nil }
                        }
                    }
                }
                Section("Avec ton compte, gratuit ou avec abonnement") {
                    ForEach(FreeChat.allCases) { f in
                        Button((engine == "web" && site == f ? "✓ " : "") + f.name) { engineRaw = "web"; siteRaw = f.rawValue }
                    }
                }
                let todo = AIProvider.allCases.filter { !$0.isReady && $0 != .apple }
                if !todo.isEmpty {
                    Section("À configurer") {
                        ForEach(todo) { p in
                            Button("\(p.label) (\(p.isPrivate ? "sur ce Mac" : p.freeNote != nil ? "clé gratuite" : "clé payante"))…") { open = false; configuring = p }
                        }
                    }
                }
            } label: { row("IA", engine == "web" ? site.name : provider.map(\.short) ?? "Choisir une IA") }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            if let p = previous {
                Toggle(isOn: $continuePlan) { Text("Reprendre à la suite de « \(p.title) »").uiFont(12.5).lineLimit(1) }
                    .toggleStyle(.checkbox)
                    .uiPadding(.top, 10)
            }
            if style == .custom {
                HStack(spacing: 8) {
                    Text("La consigne").uiFont(12, weight: .semibold)
                    Spacer()
                    let words = custom.split { $0.isWhitespace || $0.isNewline }.count
                    Text("\(words) mot\(words > 1 ? "s" : "")").uiFont(11.5).foregroundStyle(.secondary)
                    Button { open = false; enlarge = true } label: { Label("Agrandir", systemImage: "arrow.up.left.and.arrow.down.right") }
                        .buttonStyle(OutlineButton(compact: true))
                }
                .uiPadding(.top, 12).uiPadding(.bottom, 6)
                GrowingPrompt(text: $custom, maxHeight: 300)
            }
            HStack(spacing: 8) {
                if style == .custom {
                    Button("Enregistrer comme consigne…") { newName = ""; naming = true }
                        .buttonStyle(OutlineButton(compact: true))
                        .disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saved.contains { $0.text == custom })
                } else {
                    Label { Text(isPrivate ? "Reste sur ton Mac" : "Le texte est envoyé à \(engine == "web" ? site.name : provider?.short ?? "l'IA")") }
                        icon: { Image(systemName: isPrivate ? "lock" : "exclamationmark.triangle").foregroundStyle(isPrivate ? Color.secondary : Color.orange) }
                        .uiFont(11.5).foregroundStyle(.secondary).lineLimit(1)
                        .help(warning)
                }
                Spacer(minLength: 8)
                Button {
                    open = false
                    go()
                } label: {
                    HStack(spacing: 5) {
                        Text(engine == "web" ? "Envoyer à \(site.name)" : "Mettre au propre")
                        Image(systemName: "arrow.right").uiFont(10.5, weight: .bold)
                    }
                }
                .buttonStyle(PrimaryButton(compact: true))
                .keyboardShortcut(.defaultAction)
                .disabled(style == .custom && custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .uiPadding(.top, 14)
        }
        .uiPadding(14)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(spacing: 8) {
            Text(k).uiFont(12).foregroundStyle(.secondary).frame(width: 92 * uiScale, alignment: .leading)
            Text(v).uiFont(13).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: 6)
            Image(systemName: "chevron.up.chevron.down").uiFont(9.5, weight: .semibold).foregroundStyle(.tertiary)
        }
        .uiFrame(height: 34)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.line).frame(height: 1) }
        .contentShape(Rectangle())
    }

    private func loadProfiles() {
        profiles = FormatProfiles.all()
        activeProfile = FormatProfiles.active()?.id
    }

    private func label(_ p: AIProvider) -> String { p == .apple || p.model.isEmpty ? p.label : "\(p.label) · \(p.model)" }

    private var isPrivate: Bool { engine != "web" && (provider?.isPrivate ?? false) }

    private var warning: String {
        if engine == "web" { return "Le texte du cours sera envoyé à \(site.name). Il s'ouvre ici, avec la consigne et le cours prêts à coller (⌘V)." }
        guard let p = provider else { return "" }
        if p.isPrivate { return "Tout reste sur ton Mac : rien n'est envoyé sur internet." }
        return "Le texte du cours sera envoyé à \(p.short)\(p.freeTierUsesData ? " (avec l'offre gratuite, il peut servir à améliorer ses modèles)" : "")."
    }

    private func go() {
        if engine == "web" {
            let text = session.segments.map(\.text).joined(separator: " ")
            let prompt = FreeChat.rewritePrompt(style: style, custom: custom, text: text, title: session.title,
                                                previousPlan: continuePlan ? previous?.plan : nil)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            withAnimation(.easeInOut(duration: 0.25)) { web = AIWebTarget(site: site, prompt: prompt) }
            return
        }
        guard let p = provider else { return }
        UserDefaults.standard.set(p.rawValue, forKey: "ai.provider")
        state.startRewrite([session.id], style: style, custom: custom, provider: p, continuePlan: continuePlan)
        withAnimation(.easeInOut(duration: 0.25)) { web = nil }
    }
}

/// Une consigne enregistrée (« Mes consignes »).
struct SavedPrompt: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var text: String
}

enum SavedPrompts {
    private static let key = "ai.savedPrompts"
    static func all() -> [SavedPrompt] {
        guard let d = UserDefaults.standard.data(forKey: key), let l = try? JSONDecoder().decode([SavedPrompt].self, from: d) else { return [] }
        return l
    }
    static func save(_ l: [SavedPrompt]) {
        if let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: key) }
    }
    static func add(name: String, text: String) {
        var l = all()
        if let i = l.firstIndex(where: { $0.name == name }) { l[i].text = text } else { l.append(SavedPrompt(name: name, text: text)) }
        save(l)
    }
    static func remove(_ id: UUID) { save(all().filter { $0.id != id }) }
}

/// Une zone de texte qui grandit avec la consigne (jusqu'à `maxHeight`, puis elle défile).
struct GrowingPrompt: View {
    @Binding var text: String
    var maxHeight: CGFloat = 300
    @Environment(\.uiScale) private var uiScale
    var body: some View {
        ZStack(alignment: .topLeading) {
            // le texte invisible donne la hauteur
            Text(text.isEmpty ? " \n \n " : text + "\n")
                .uiFont(13).lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .uiPadding(.horizontal, 11).uiPadding(.vertical, 8)
                .opacity(0)
                .accessibilityHidden(true)
            TextEditor(text: $text)
                .uiFont(13).lineSpacing(2)
                .scrollContentBackground(.hidden)
                .uiPadding(.horizontal, 6).uiPadding(.vertical, 8)
            if text.isEmpty {
                Text("Ta consigne : ex. « Fais-en un tableau des arrêts cités avec leur apport »")
                    .uiFont(13).foregroundStyle(.secondary)
                    .uiPadding(.horizontal, 11).uiPadding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxHeight: maxHeight * uiScale)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
    }
}

/// La consigne libre, en grand (⤢ Agrandir).
struct BigPromptSheet: View {
    @AppStorage("ai.customPrompt") private var custom = ""
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Consigne libre").uiFont(16, weight: .bold)
                Spacer()
                let words = custom.split { $0.isWhitespace || $0.isNewline }.count
                Text("\(words) mot\(words > 1 ? "s" : "")").uiFont(12).foregroundStyle(.secondary)
            }
            TextEditor(text: $custom)
                .uiFont(13.5).lineSpacing(3)
                .scrollContentBackground(.hidden)
                .uiPadding(8)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
            HStack {
                Text("Enregistrée au fur et à mesure.").uiFont(12).foregroundStyle(.secondary)
                Spacer()
                Button("Terminé") { dismiss() }.buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
            }
        }
        .uiPadding(20)
        .uiFrame(width: 680, height: 540)
    }
}

/// La consigne libre, sous la barre du cours, sur toute la largeur.
struct AICustomField: View {
    @AppStorage("ai.customPrompt") private var stored = ""
    /// Texte tapé : gardé ici, enregistré un instant après la dernière frappe (rien d'autre n'est recalculé en tapant).
    @State private var custom = ""
    @State private var pending: DispatchWorkItem?
    var body: some View {
        // hauteur fixe : le texte défile dedans (trackpad, molette), la page ne bouge pas
        TextEditor(text: $custom)
            .uiFont(13)
            .scrollContentBackground(.hidden)
            .uiPadding(.horizontal, 6)
            .uiPadding(.vertical, 6)
            .uiHeight(88)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
            .overlay(alignment: .topLeading) {
                if custom.isEmpty {
                    Text("Ta consigne : ex. « Fais-en un tableau des arrêts cités avec leur apport »")
                        .uiFont(13).foregroundStyle(.secondary)
                        .uiPadding(.horizontal, 11).uiPadding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { custom = stored }
            .onChange(of: custom) { _, v in
                pending?.cancel()
                let w = DispatchWorkItem { if stored != v { stored = v } }
                pending = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
            }
            .onDisappear { if stored != custom { stored = custom } }
    }
}

/// Sous la barre : le site de l'IA, ou la mise en page déjà faite, sur toute la largeur.
struct AIWorkArea: View {
    let session: Session
    @Binding var web: AIWebTarget?
    var searching: Binding<Bool> = .constant(false)
    var pageScroll = false

    var body: some View {
        Group {
            if let w = web {
                AIWebPane(site: w.site, prompt: w.prompt, sessionID: session.id, topInset: 10) {
                    withAnimation(.easeInOut(duration: 0.25)) { web = nil }
                }
                .transition(.opacity)
            } else {
                RewritePanel(session: session, searching: searching, pageScroll: pageScroll).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.page)
        .clipShape(shape)
        .overlay(shape.stroke(Color.line))
    }

    /// Mise en page : arrondie en haut seulement, elle va jusqu'au bas de la fenêtre. Site de l'IA : carte arrondie.
    private var shape: UnevenRoundedRectangle {
        let bottom: CGFloat = 14
        return UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: bottom, bottomTrailingRadius: bottom, topTrailingRadius: 14)
    }
}


/// Petite icône : son texte s'affiche dans une bulle quand on passe dessus (ou qu'on clique).
struct HoverNote: View {
    let symbol: String
    var tint: Color = .secondary
    let text: String
    @State private var show = false
    @State private var hovering = false
    var body: some View {
        Image(systemName: symbol)
            .uiFont(12.5)
            .foregroundStyle(tint)
            .uiFrame(width: 22, height: 28)
            .contentShape(Rectangle())
            .onHover { h in
                hovering = h
                if h { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if hovering { show = true } } }
                else { show = false }
            }
            .onTapGesture { show.toggle() }
            .popover(isPresented: $show, arrowEdge: .bottom) {
                Text(text).uiFont(12.5).fixedSize(horizontal: false, vertical: true)
                    .uiPadding(12).frame(width: 280, alignment: .leading)
            }
    }
}
