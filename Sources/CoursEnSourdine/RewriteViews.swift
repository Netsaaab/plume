import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fenêtre « Mise en page par l'IA » : consigne (condensé → détaillé, ou libre) et IA à utiliser.
struct RewriteSheet: View {
    let target: RewriteTarget
    @EnvironmentObject var state: AppState
    @AppStorage("ai.lastStyle") private var styleRaw = AIStyle.structured.rawValue
    @AppStorage("ai.customPrompt") private var custom = ""
    @State private var provider: AIProvider?

    private var style: AIStyle { AIStyle(rawValue: styleRaw) ?? .structured }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 18))
                    .frame(width: 40, height: 40).background(Color.soft, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mise en page par l'IA").font(.system(size: 19, weight: .bold))
                    Text(target.label).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Text("Du plus condensé au plus détaillé").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(AIStyle.allCases) { s in
                    Button { styleRaw = s.rawValue } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: s.icon)
                                Text(s.title).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                if style == s { Image(systemName: "checkmark.circle.fill") }
                            }
                            Text(s.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
                        .background(style == s ? Color.soft : Color.page, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(style == s ? Color.primary : Color.line, lineWidth: style == s ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if style == .custom {
                TextEditor(text: $custom)
                    .font(.system(size: 13))
                    .frame(height: 80)
                    .padding(6)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                    .overlay(alignment: .topLeading) {
                        if custom.isEmpty {
                            Text("ex. « Fais-en un tableau des arrêts cités avec leur apport », « Prépare 10 questions de révision »…")
                                .font(.system(size: 13)).foregroundStyle(.secondary).padding(11).allowsHitTesting(false)
                        }
                    }
            }
            Text("IA").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if AIProvider.ready.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Aucune IA n'est prête.").font(.system(size: 13.5, weight: .semibold))
                    Text("Active Apple Intelligence, installe une IA locale (Ollama, LM Studio), ou ajoute la clé d'une IA en ligne.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Button("Configurer une IA…") {
                        state.rewriteTarget = nil
                        state.go(.settings)
                    }
                    .buttonStyle(OutlineButton(compact: true))
                }
            } else {
                HStack(spacing: 10) {
                    Picker("", selection: Binding(get: { provider ?? AIProvider.preferred ?? .apple }, set: { provider = $0 })) {
                        ForEach(AIProvider.ready) { p in
                            Text(p == .apple || p.model.isEmpty ? p.label : "\(p.label) · \(p.model)").tag(p)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 380)
                    Button("Autres IA…") {
                        state.rewriteTarget = nil
                        state.go(.settings)
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 12.5))
                }
                let chosen = provider ?? AIProvider.preferred ?? .apple
                Label(chosen.isPrivate ? "Tout reste sur ton Mac : rien n'est envoyé sur internet."
                      : "Le texte du cours sera envoyé à \(chosen.short) pour la mise en page.",
                      systemImage: chosen.isPrivate ? "lock" : "exclamationmark.triangle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(chosen.isPrivate ? Color.secondary : Color.orange)
                if chosen == .apple {
                    Text("L'IA d'Apple lit le cours par petits morceaux : un long cours peut prendre plusieurs minutes.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Annuler") { state.rewriteTarget = nil }.buttonStyle(OutlineButton())
                Button("Mettre en page") {
                    let p = provider ?? AIProvider.preferred ?? .apple
                    UserDefaults.standard.set(p.rawValue, forKey: "ai.provider")
                    state.startRewrite(target.sessionIDs, style: style, custom: custom, provider: p)
                    state.rewriteTarget = nil
                }
                .buttonStyle(PrimaryButton())
                .keyboardShortcut(.defaultAction)
                .disabled(AIProvider.ready.isEmpty || (style == .custom && custom.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(24)
        .frame(width: 600)
    }
}

/// Bouton « Mise en page IA ».
struct RewriteButton: View {
    let ids: [UUID]
    let label: String
    var compact = true
    @EnvironmentObject var state: AppState
    var body: some View {
        Button { state.askRewrite(ids, label: label) } label: {
            Label("Mise en page IA", systemImage: "sparkles")
        }
        .buttonStyle(OutlineButton(compact: compact))
        .help("Remettre le cours en forme avec une IA : fiche condensée, cours structuré, cours détaillé ou consigne libre")
    }
}

/// Onglet « Mise en page » d'un cours : versions, lecture, copie, export.
struct RewritePanel: View {
    let session: Session
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.textSize) private var textSize = 1
    @State private var selected: UUID?
    @State private var confirmDelete = false
    @State private var copied = false

    private var current: Rewrite? {
        session.rewrites.first { $0.id == selected } ?? session.rewrites.last
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if session.rewrites.count > 1 {
                    Menu {
                        ForEach(session.rewrites.reversed()) { r in Button(r.label) { selected = r.id } }
                    } label: {
                        Text(current?.label ?? "Version")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 10).frame(height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                } else if let c = current {
                    Text(c.label).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                if state.rewritingIDs.contains(session.id), let st = state.rewriteStatus {
                    ProgressView().controlSize(.small)
                    Text(st).font(.system(size: 12.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                RewriteButton(ids: [session.id], label: session.title)
                if let c = current {
                    Button(copied ? "Copié ✓" : "Copier") {
                        CourseExport.copyText(c.text)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    .buttonStyle(OutlineButton(compact: true))
                    Menu("Exporter") {
                        Button("Markdown (.md)…") { export(c, ext: "md") }
                        Button("Texte (.txt)…") { export(c, ext: "txt") }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 10).frame(height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                    DeleteIcon { confirmDelete = true }
                }
            }
            .frame(maxWidth: 820)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                if let c = current {
                    MarkdownView(text: c.text, size: TextSize.body(textSize))
                        .frame(maxWidth: 820, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(.secondary)
                        Text(state.rewritingIDs.contains(session.id) ? "Mise en page en cours…" : "Pas encore de mise en page pour ce cours.")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Choisis une fiche condensée, un cours structuré, un cours détaillé ou ta propre consigne.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                }
            }
        }
        .confirmationDialog("Supprimer cette mise en page ?", isPresented: $confirmDelete) {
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
                        .font(.system(size: level == 1 ? size + 10 : level == 2 ? size + 5 : size + 2, weight: .bold))
                        .padding(.top, level == 1 ? 6 : 8)
                case .bullet(let indent, let t):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(t)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: size))
                    .padding(.leading, CGFloat(indent) * 18)
                case .numbered(let n, let t):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n).foregroundStyle(.secondary).monospacedDigit()
                        Text(inline(t)).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: size))
                case .quote(let t):
                    Text(inline(t))
                        .font(.system(size: size).italic())
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.line).frame(width: 3) }
                case .para(let t):
                    Text(inline(t)).font(.system(size: size)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                case .rule:
                    Divider().padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Réglages : les IA

struct AISettingsCard: View {
    @State private var editing: AIProvider?
    @State private var refresh = 0
    @AppStorage("ai.provider") private var preferredRaw = ""

    var body: some View {
        Card {
            Text("Intelligence artificielle (mise en page)").font(.system(size: 15, weight: .semibold))
            Text("Pour remettre tes cours en forme. Avec l'IA d'Apple ou une IA locale, tout reste sur ce Mac ; avec une IA en ligne, le texte du cours est envoyé à ce service, avec ta clé.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            let _ = refresh
            ForEach(AIProvider.allCases) { p in
                SettingRow(title: p.label, detail: detail(p)) {
                    if p.isPrivate { PrivateBadge() }
                    if p.isReady {
                        Text(preferredRaw == p.rawValue ? "Par défaut" : "Prête").font(.system(size: 12))
                            .foregroundStyle(preferredRaw == p.rawValue ? Color.primary : Color.green)
                    }
                    if p != .apple {
                        Button(p.isReady ? "Modifier" : "Configurer") { editing = p }.buttonStyle(OutlineButton(compact: true))
                    }
                }
                .contextMenu {
                    if p.isReady { Button("Utiliser par défaut") { preferredRaw = p.rawValue } }
                    if p != .apple { Button("Configurer…") { editing = p } }
                }
            }
            if AIProvider.ready.count > 1 {
                SettingRow(title: "IA par défaut") {
                    Picker("", selection: $preferredRaw) {
                        ForEach(AIProvider.ready) { p in Text(p.short).tag(p.rawValue) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        }
        .sheet(item: $editing, onDismiss: { refresh += 1 }) { p in AIProviderSheet(provider: p) }
    }

    private func detail(_ p: AIProvider) -> String {
        switch p {
        case .apple: return Analyzer.modelAvailable ? "Disponible sur ce Mac" : "Apple Intelligence n'est pas activée sur ce Mac"
        case .local: return p.isReady ? "\(p.baseURL)\(p.model.isEmpty ? "" : " · \(p.model)")" : "Ollama, LM Studio… sur ce Mac"
        default: return p.isReady ? "Modèle : \(p.model)" : "Avec ta clé personnelle"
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
            Text(provider.label).font(.system(size: 19, weight: .bold))
            Text(provider.keyHelp).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if provider.hasURL {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Adresse de l'API").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    TextField(provider == .local ? "http://localhost:11434/v1 (Ollama) ou http://localhost:1234/v1 (LM Studio)" : "https://…/v1",
                              text: $url).textFieldStyle(.roundedBorder)
                }
            }
            if provider.needsKey {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Clé d'API").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    SecureField("Colle ta clé ici", text: $key).textFieldStyle(.roundedBorder)
                    Text("Gardée dans le trousseau de ce Mac.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Modèle").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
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
                Label("Avec cette IA, le texte des cours que tu mets en page est envoyé à \(provider.short).", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(.orange)
            }
            if let message {
                Text(message).font(.system(size: 12.5)).foregroundStyle(ok ? .green : .red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if provider.needsKey || provider == .local {
                    Button("Retirer", role: .destructive) {
                        AIKeys.set(provider, nil)
                        provider.enabled = false
                        dismiss()
                    }
                    .buttonStyle(.plain).foregroundStyle(.red)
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
        .padding(24)
        .frame(width: 520)
        .onAppear {
            key = provider.key ?? ""
            url = provider.baseURL
            model = UserDefaults.standard.string(forKey: "ai.\(provider.rawValue).model") ?? ""
        }
    }

    private func save() {
        if provider.needsKey { AIKeys.set(provider, key.trimmingCharacters(in: .whitespacesAndNewlines)) }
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
