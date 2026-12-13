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
            .popover(isPresented: $open, arrowEdge: .bottom) { panel.uiFrame(width: 500).opaquePopover() }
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
                customName = n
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

    /// La consigne libre a-t-elle des changements pas encore enregistrés ?
    private var unsaved: Bool {
        let t = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !saved.contains { $0.text == custom }
    }
    /// Le nom affiché en tête de la consigne.
    private var promptTitle: String {
        if let s = saved.first(where: { $0.text == custom }) { return s.name }
        if !customName.isEmpty, saved.contains(where: { $0.name == customName }) { return "\(customName) (modifiée)" }
        return "Nouvelle consigne"
    }
    private func saveCustom() {
        if !customName.isEmpty, saved.contains(where: { $0.name == customName }) {
            SavedPrompts.add(name: customName, text: custom)
            saved = SavedPrompts.all()
        } else {
            newName = ""; naming = true
        }
    }

    /// La petite fenêtre (proposition 239) : le résultat en trois tuiles, la consigne libre en entier, Forme et IA, un grand bouton.
    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Mettre au propre").uiFont(14.5, weight: .bold)
            HStack(spacing: 8) {
                styleTile(.condensed, "Fiche", "doc.plaintext")
                styleTile(.detailed, "Cours détaillé", "doc.richtext")
                styleTile(.custom, "Ma consigne", "pencil")
            }
            .uiPadding(.top, 12)
            if style == .custom {
                promptCard.uiPadding(.top, 10)
            } else {
                Text(style.subtitle).uiFont(11.5).foregroundStyle(.secondary).lineLimit(2).uiPadding(.top, 8)
            }
            VStack(spacing: 0) {
                // proposition 245 : ⚙ (réglages du profil) et ＋ (nouveau profil) juste avant le chevron
                ProfileRow(label: "Forme", value: profiles.first { $0.id == activeProfile }?.name ?? "Par défaut", icon: "paintbrush",
                           settingsHelp: "Réglages de cette mise en forme", newHelp: "Nouvelle mise en forme",
                           onSettings: { open = false; formatting = true },
                           onNew: {
                               var list = FormatProfiles.all()
                               let base = FormatProfiles.active()?.prefs ?? FormatPrefs.current
                               let n = FormatProfile(name: "Nouvelle mise en forme", prefs: base)
                               list.append(n)
                               FormatProfiles.save(list, active: n.id)
                               FormatProfiles.activate(n.id, forSubject: subjectID)
                               loadProfiles()
                               open = false; formatting = true
                           }) {
                    ForEach(profiles) { p in
                        Button((p.id == activeProfile ? "✓ " : "") + p.name) {
                            FormatProfiles.activate(p.id, forSubject: subjectID)
                            activeProfile = p.id
                        }
                    }
                }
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
                } label: { row("IA", engine == "web" ? site.name : provider.map(\.short) ?? "Choisir une IA", icon: "sparkles", last: true) }
                .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            }
            .uiPadding(.top, 8)
            if let p = previous {
                Toggle(isOn: $continuePlan) { Text("Reprendre à la suite de « \(p.title) »").uiFont(12).lineLimit(1) }
                    .toggleStyle(.checkbox)
                    .uiPadding(.top, 10)
            }
            Button {
                open = false
                go()
            } label: {
                HStack(spacing: 5) {
                    Text(engine == "web" ? "Envoyer à \(site.name)" : "Mettre au propre")
                    Image(systemName: "arrow.right").uiFont(10.5, weight: .bold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton())
            .keyboardShortcut(.defaultAction)
            .disabled(style == .custom && custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .uiPadding(.top, 14)
            Label { Text(isPrivate ? "Tout reste sur ton Mac" : "Le texte du cours est envoyé à \(engine == "web" ? site.name : provider?.short ?? "l'IA")") }
                icon: { Image(systemName: isPrivate ? "lock" : "exclamationmark.triangle").foregroundStyle(isPrivate ? Color.secondary : Color.orange) }
                .uiFont(11).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: .infinity)
                .uiPadding(.top, 8)
                .help(warning)
        }
        .uiPadding(16)
    }

    private func styleTile(_ st: AIStyle, _ name: String, _ icon: String) -> some View {
        let on = style == st
        return Button { choice = st.rawValue } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).uiFont(11, weight: .semibold)
                    .foregroundStyle(on ? Color.page : Color.secondary)
                    .uiFrame(width: 24, height: 24)
                    .background(on ? Color.primary : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                Text(name).uiFont(12.5, weight: on ? .bold : .semibold).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .uiPadding(.horizontal, 10)
            .uiFrame(height: 42)
            .frame(maxWidth: .infinity)
            .background(on ? Color.primary.opacity(0.05) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.primary : Color.line, lineWidth: on ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(PressStyle())
        .help(st.subtitle)
    }

    /// La consigne libre, lue en entier ; en tête son nom (menu de « Mes consignes ») ; au pied, le rappel s'il reste à l'enregistrer.
    private var promptCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Menu {
                    Section("Mes consignes") {
                        ForEach(saved) { sp in
                            Button((custom == sp.text ? "✓ " : "") + sp.name) { custom = sp.text; customName = sp.name }
                        }
                        Button("Nouvelle consigne") { custom = ""; customName = "" }
                    }
                    if !saved.isEmpty {
                        Menu("Supprimer une consigne") {
                            ForEach(saved) { sp in Button(sp.name) { SavedPrompts.remove(sp.id); saved = SavedPrompts.all() } }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(promptTitle).uiFont(12, weight: .semibold).lineLimit(1)
                        Image(systemName: "chevron.down").uiFont(8.5, weight: .bold).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden).fixedSize()
                Spacer()
                let words = custom.split { $0.isWhitespace || $0.isNewline }.count
                Text("\(words) mot\(words > 1 ? "s" : "")").uiFont(11).foregroundStyle(.secondary)
                Button { open = false; enlarge = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").uiFont(10.5) }
                    .buttonStyle(OutlineButton(compact: true))
                    .help("Agrandir pour écrire")
            }
            .uiPadding(.horizontal, 10).uiPadding(.vertical, 6)
            .background(Color.primary.opacity(0.03))
            Rectangle().fill(Color.line).frame(height: 1)
            GrowingPrompt(text: $custom, maxHeight: 260, framed: false)
            if unsaved {
                Rectangle().fill(Color.line).frame(height: 1)
                HStack(spacing: 6) {
                    Circle().fill(Color.orange).uiFrame(width: 6, height: 6)
                    Text("Modifiée, pas encore enregistrée").uiFont(11.5).foregroundStyle(.secondary)
                    Spacer()
                    Button("Enregistrer") { saveCustom() }
                        .buttonStyle(PressStyle())
                        .uiFont(11.5, weight: .semibold)
                }
                .uiPadding(.horizontal, 10).uiPadding(.vertical, 6)
            }
        }
        .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
    }

    private func row(_ k: String, _ v: String, icon: String, last: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).uiFont(11.5).foregroundStyle(.secondary).frame(width: 18 * uiScale)
            Text(k).uiFont(12).foregroundStyle(.secondary).frame(width: 52 * uiScale, alignment: .leading)
            Text(v).uiFont(13).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: 6)
            Image(systemName: "chevron.up.chevron.down").uiFont(9.5, weight: .semibold).foregroundStyle(.tertiary)
        }
        .uiFrame(height: 38)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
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
            let text = session.isDocument ? session.documentMarkdown : session.segments.map(\.text).joined(separator: " ")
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
    /// Avec son propre cadre (sinon, posée dans une carte).
    var framed = true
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
        .background(framed ? Color.page : Color.clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(framed ? Color.line : Color.clear))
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


/// Une ligne de choix de profil (proposition 245) : le menu, puis ⚙ et ＋, et le chevron tout à droite comme les autres lignes.
struct ProfileRow<Items: View>: View {
    let label: String
    let value: String
    let icon: String
    var settingsHelp = "Réglages du profil"
    var newHelp = "Nouveau profil"
    /// Filet sous la ligne (fenêtre Créer) plutôt qu'au-dessus (fenêtre Mettre au propre).
    var lineBelow = false
    var onSettings: () -> Void
    var onNew: () -> Void
    @ViewBuilder var items: () -> Items
    @Environment(\.uiScale) private var uiScale

    var body: some View {
        HStack(spacing: 6) {
            Menu { items() } label: {
                HStack(spacing: 8) {
                    Image(systemName: icon).uiFont(11.5).foregroundStyle(.secondary).frame(width: 18 * uiScale)
                    Text(label).uiFont(12).foregroundStyle(.secondary).frame(width: 52 * uiScale, alignment: .leading)
                    Text(value).uiFont(13).foregroundStyle(.primary).lineLimit(1)
                    Spacer(minLength: 6)
                }
                .uiFrame(height: 38)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
            square("gearshape", settingsHelp, onSettings)
            square("plus", newHelp, onNew)
            Menu { items() } label: {
                Image(systemName: "chevron.up.chevron.down").uiFont(9.5, weight: .semibold).foregroundStyle(.tertiary)
                    .uiFrame(width: 14, height: 38).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
        }
        .overlay(alignment: lineBelow ? .bottom : .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    private func square(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).uiFont(10.5, weight: .semibold).foregroundStyle(.secondary)
                .uiFrame(width: 24, height: 24)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}
