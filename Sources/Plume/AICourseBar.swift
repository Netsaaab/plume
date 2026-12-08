import AppKit
import SwiftUI

/// Le site d'IA ouvert dans l'onglet Mise en page IA, avec la consigne et le cours prêts à coller.
struct AIWebTarget: Equatable {
    var site: FreeChat
    var prompt: String
}

/// Onglet Mise en page IA d'un cours : dans la barre du cours, la consigne, l'IA et le bouton.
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

    var body: some View {
        HStack(spacing: 8) {
            // la consigne
            ToolMenu(icon: "doc.text", title: style.title) {
                ForEach(AIStyle.choices) { s in
                    Button((style == s ? "✓ " : "") + s.title) { choice = s.rawValue }
                }
                if let p = previous {
                    Divider()
                    Toggle("Reprendre à la suite de « \(p.title) »", isOn: $continuePlan)
                }
            }
            .help(style.subtitle)

            // l'IA : prêtes, avec son compte (les sites), à configurer
            ToolMenu(icon: "sparkles", title: engine == "web" ? site.name : provider.map(\.short) ?? "Choisir une IA") {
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
                            Button("\(p.label) (\(p.isPrivate ? "sur ce Mac" : p.freeNote != nil ? "clé gratuite" : "clé payante"))…") { configuring = p }
                        }
                    }
                }
            }
            .help(engine == "web" ? "Avec ton compte \(site.name), gratuit ou avec abonnement" : provider.map(label) ?? "")

            // la mise en forme : choix du profil (retenu pour la matière), ou réglages
            Menu {
                ForEach(profiles) { p in
                    Button((p.id == activeProfile ? "✓ " : "") + p.name) {
                        FormatProfiles.activate(p.id, forSubject: subjectID)
                        activeProfile = p.id
                    }
                }
                Divider()
                Button("Modifier la mise en forme…") { formatting = true }
            } label: {
                Image(systemName: "paintbrush").uiFont(12)
            }
            .menuStyle(.button)
            .buttonStyle(OutlineButton(compact: true))
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Mise en forme : \(profiles.first { $0.id == activeProfile }?.name ?? "") — surligner, encadrer, couleurs, plan, police")

            HoverNote(symbol: isPrivate ? "lock" : "exclamationmark.triangle",
                      tint: isPrivate ? Color.secondary : Color.orange, text: warning)

            if running {
                ProgressView().controlSize(.small).uiFrame(width: 30)
            } else {
                Button { go() } label: {
                    HStack(spacing: 5) {
                        Text(engine == "web" ? "Envoyer à \(site.name)" : "Mettre en page")
                        Image(systemName: "arrow.right").uiFont(10.5, weight: .bold)
                    }
                }
                .buttonStyle(PrimaryButton(compact: true))
                .fixedSize()
                    .disabled(style == .custom && custom.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .sheet(item: $configuring, onDismiss: {
            if let p = lastConfigured, p.isReady { engineRaw = p.rawValue }
        }) { p in
            AIProviderSheet(provider: p).onAppear { lastConfigured = p }
        }
        .sheet(isPresented: $formatting, onDismiss: loadProfiles) { FormatSheet(subject: subjectID) }
        .onAppear {
            if choice == AIStyle.structured.rawValue { choice = AIStyle.detailed.rawValue }
            // la matière a son profil : on le reprend
            if let p = FormatProfiles.forSubject(subjectID), p != FormatProfiles.activeID { FormatProfiles.activate(p) }
            loadProfiles()
        }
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
