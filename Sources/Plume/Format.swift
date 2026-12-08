import AppKit
import CoreText
import UniformTypeIdentifiers
import SwiftUI

/// Mise en forme choisie par l'utilisateur, ajoutée à toutes les consignes de mise en page IA :
/// des règles (« les définitions » : surligné, encadré, souligné, couleur, gras, italique), le plan niveau par niveau
/// (avec les mêmes réglages), et le texte (police, taille, interligne, alignement, puces).
/// L'IA marque le texte ; Plume applique les vraies couleurs et polices à l'écran et quand on copie vers Word ou Pages.
struct FormatPrefs: Codable, Equatable {
    /// Une chose à repérer dans le texte, et comment l'afficher.
    struct Rule: Codable, Equatable, Identifiable {
        var id = UUID()
        var what: String
        var highlight: String? = nil
        var box: String? = nil
        var underline = false
        var color: String? = nil
        var bold = false
        var italic = false
        var hasStyle: Bool { highlight != nil || box != nil || underline || color != nil || bold || italic }
    }
    struct Level: Codable, Equatable, Identifiable {
        var id = UUID()
        var numbering: String
        var color: String
        var bold = true
        var italic = false
        var underline = false
        var font: String
        var size: Double
        var highlight: String? = nil
        var box: String? = nil
    }
    // anciennes rubriques (Surligner, Encadrer, Souligner, Couleurs et styles), lues pour les reprendre en règles
    private struct OldMark: Codable { var what: String; var color: String }
    private struct OldElement: Codable { var name: String; var color: String; var bold: Bool?; var italic: Bool?; var underline: Bool? }

    var enabled = true
    var rules: [Rule]
    var levels: [Level]
    var bodyFont: String
    var bodySize: Double
    var lineSpacing: Double = 1
    var justify = false
    var bullet = "•"
    var details = ""

    static let key = "ai.format"
    static let bullets = ["•", "–", "▸", "○"]
    static let spacings: [(Double, String)] = [(1, "Simple"), (1.15, "1,15"), (1.5, "1,5"), (2, "Double")]

    init(enabled: Bool = true, rules: [Rule], levels: [Level], bodyFont: String, bodySize: Double,
         lineSpacing: Double = 1, justify: Bool = false, bullet: String = "•", details: String = "") {
        self.enabled = enabled; self.rules = rules; self.levels = levels; self.bodyFont = bodyFont; self.bodySize = bodySize
        self.lineSpacing = lineSpacing; self.justify = justify; self.bullet = bullet; self.details = details
    }

    enum CodingKeys: String, CodingKey {
        case enabled, rules, levels, bodyFont, bodySize, lineSpacing, justify, bullet, details
        case highlights, boxes, underlines, elements
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FormatPrefs.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        levels = (try? c.decodeIfPresent([Level].self, forKey: .levels)) ?? d.levels
        bodyFont = try c.decodeIfPresent(String.self, forKey: .bodyFont) ?? d.bodyFont
        bodySize = try c.decodeIfPresent(Double.self, forKey: .bodySize) ?? d.bodySize
        lineSpacing = try c.decodeIfPresent(Double.self, forKey: .lineSpacing) ?? 1
        justify = try c.decodeIfPresent(Bool.self, forKey: .justify) ?? false
        bullet = try c.decodeIfPresent(String.self, forKey: .bullet) ?? "•"
        details = try c.decodeIfPresent(String.self, forKey: .details) ?? ""
        if let r = try? c.decodeIfPresent([Rule].self, forKey: .rules) {
            rules = r
        } else if c.contains(.highlights) || c.contains(.elements) || c.contains(.boxes) || c.contains(.underlines) {
            rules = Self.migrate(highlights: (try? c.decodeIfPresent([OldMark].self, forKey: .highlights)) ?? [],
                                 boxes: (try? c.decodeIfPresent([OldMark].self, forKey: .boxes)) ?? [],
                                 underlines: (try? c.decodeIfPresent([String].self, forKey: .underlines)) ?? [],
                                 elements: (try? c.decodeIfPresent([OldElement].self, forKey: .elements)) ?? [])
        } else {
            rules = d.rules
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(rules, forKey: .rules)
        try c.encode(levels, forKey: .levels)
        try c.encode(bodyFont, forKey: .bodyFont)
        try c.encode(bodySize, forKey: .bodySize)
        try c.encode(lineSpacing, forKey: .lineSpacing)
        try c.encode(justify, forKey: .justify)
        try c.encode(bullet, forKey: .bullet)
        try c.encode(details, forKey: .details)
    }

    /// Les anciennes rubriques deviennent des règles ; un élément coloré qui porte le même nom
    /// qu'une chose surlignée s'y ajoute (« les définitions » surlignées + « Définitions » en gras → une seule règle).
    private static func migrate(highlights: [OldMark], boxes: [OldMark], underlines: [String], elements: [OldElement]) -> [Rule] {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        var out: [Rule] = []
        for m in highlights where !clean(m.what).isEmpty { out.append(Rule(what: m.what, highlight: m.color)) }
        for m in boxes where !clean(m.what).isEmpty { out.append(Rule(what: m.what, box: m.color)) }
        for u in underlines where !clean(u).isEmpty { out.append(Rule(what: u, underline: true)) }
        for e in elements where !clean(e.name).isEmpty {
            let key = clean(e.name).lowercased()
            if let i = out.firstIndex(where: { $0.what.lowercased().contains(key) }) {
                out[i].color = e.color; out[i].bold = e.bold ?? false; out[i].italic = e.italic ?? false
                if e.underline ?? false { out[i].underline = true }
            } else {
                out.append(Rule(what: "les " + key, underline: e.underline ?? false, color: e.color,
                                bold: e.bold ?? false, italic: e.italic ?? false))
            }
        }
        return out
    }

    static let numberings = ["I.", "A.", "1.", "a)", "1.1", "1°", "§ 1.", "Partie 1 –", "Titre 1 –", "Chapitre 1 –", "—", "•", "Sans numéro"]

    static var defaults: FormatPrefs {
        FormatPrefs(
            rules: [Rule(what: "les définitions", highlight: "#FDE68A", bold: true),
                    Rule(what: "les exemples", color: "#047857", italic: true),
                    Rule(what: "les citations", color: "#6B7280", italic: true)],
            levels: [Level(numbering: "I.", color: "#1E3A8A", font: "Helvetica Neue", size: 16),
                     Level(numbering: "A.", color: "#1E3A8A", font: "Helvetica Neue", size: 14),
                     Level(numbering: "1.", color: "#16181D", font: "Helvetica Neue", size: 12.5),
                     Level(numbering: "a)", color: "#16181D", bold: false, italic: true, font: "Helvetica Neue", size: 12)],
            bodyFont: "Helvetica Neue", bodySize: 12)
    }

    /// Sobre : noir et blanc, sans surlignage.
    static var sober: FormatPrefs {
        var f = defaults
        f.rules = [Rule(what: "les définitions", bold: true), Rule(what: "les exemples", italic: true)]
        for i in f.levels.indices { f.levels[i].color = "#000000"; f.levels[i].highlight = nil; f.levels[i].box = nil }
        return f
    }

    /// La mise en forme du profil actif (recopiée sous `key` pour que l'affichage suive).
    static var current: FormatPrefs {
        guard let s = UserDefaults.standard.string(forKey: key), let d = s.data(using: .utf8),
              let f = try? JSONDecoder().decode(FormatPrefs.self, from: d) else { return defaults }
        return f
    }

    func save() {
        if let d = try? JSONEncoder().encode(self), let s = String(data: d, encoding: .utf8) {
            UserDefaults.standard.set(s, forKey: Self.key)
        }
    }

    /// Les règles qui comptent : quelque chose à repérer, et au moins un style. Leur rang donne le n° des balises.
    var activeRules: [Rule] { rules.filter { !$0.what.trimmingCharacters(in: .whitespaces).isEmpty && $0.hasStyle } }

    /// Ce qui s'ajoute à la consigne envoyée à l'IA.
    var prompt: String {
        guard enabled else { return "" }
        var lines: [String] = []
        if !levels.isEmpty {
            let marks = ["#", "##", "###", "####", "#####", "######"]
            let plan = levels.prefix(6).enumerated().map { i, l in
                "niveau \(i + 1) (titre « \(marks[i]) ») : \(l.numbering == "Sans numéro" || l.numbering.trimmingCharacters(in: .whitespaces).isEmpty ? "sans numérotation" : "numérotation sur le modèle « \(l.numbering) »")"
            }.joined(separator: " ; ")
            lines.append("- Plan en titres Markdown, au plus \(levels.count) niveau\(levels.count > 1 ? "x" : "") : \(plan). Écris la numérotation au début de chaque titre. Chaque titre est une ligne qui commence par des # (jamais un simple paragraphe ni du gras), sans antislash dans la numérotation.")
        }
        let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { lines.append("- Précisions sur le plan : \(d)") }
        for (i, r) in activeRules.enumerated() {
            if r.box != nil {
                lines.append("- Mets \(r.what) dans un paragraphe à part, entouré de <box n=\"\(i + 1)\">…</box>.")
            } else {
                lines.append("- Entoure \(r.what) avec <r n=\"\(i + 1)\">…</r>.")
            }
        }
        guard !lines.isEmpty else { return "" }
        if activeRules.count > 1 {
            lines.append("- Ces balises se cumulent : un passage peut en contenir un autre (ex. un article à repérer à l'intérieur d'un exemple). Imbrique-les et ferme-les dans l'ordre inverse.")
        }
        return "\n\nMISE EN FORME À RESPECTER :\n" + lines.joined(separator: "\n")
            + "\nN'utilise ces balises que pour ces éléments, sans les expliquer ; pas d'autre balise HTML."
    }

    /// La numérotation n°k d'après un modèle (« I. » → « II. », « Titre 1 – » → « Titre 2 – », « a) » → « b) »).
    static func number(_ model: String, _ k: Int) -> String? {
        let m = model.trimmingCharacters(in: .whitespaces)
        if m.isEmpty || m == "Sans numéro" { return nil }
        let romans = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"]
        if let r = m.range(of: #"\b(I|II|III|IV|V)\b"#, options: .regularExpression) { return m.replacingCharacters(in: r, with: romans[min(k, 8) - 1]) }
        if let r = m.range(of: #"\d+"#, options: [.regularExpression, .backwards]) { return m.replacingCharacters(in: r, with: String(k)) }
        if let r = m.range(of: #"\b[a-h]\b"#, options: .regularExpression) { return m.replacingCharacters(in: r, with: String(UnicodeScalar(96 + min(k, 8))!)) }
        if let r = m.range(of: #"\b[A-H]\b"#, options: .regularExpression) { return m.replacingCharacters(in: r, with: String(UnicodeScalar(64 + min(k, 8))!)) }
        return m
    }

    /// Le style d'un titre de niveau `n` (1 = le plus haut), s'il est réglé.
    func level(_ n: Int) -> Level? {
        guard enabled, n >= 1, n <= levels.count else { return nil }
        return levels[n - 1]
    }
}

// MARK: - Profils de mise en forme (un par type de cours, nommés)

struct FormatProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var prefs: FormatPrefs
}

enum FormatProfiles {
    static let listKey = "ai.formatProfiles"
    static let activeKey = "ai.formatActive"
    static let bySubjectKey = "ai.formatBySubject"

    static func all() -> [FormatProfile] {
        if let s = UserDefaults.standard.string(forKey: listKey), let d = s.data(using: .utf8),
           let list = try? JSONDecoder().decode([FormatProfile].self, from: d), !list.isEmpty { return list }
        // premier usage : la mise en forme actuelle devient « Mon style »
        let first = FormatProfile(name: "Mon style", prefs: FormatPrefs.current)
        save([first], active: first.id)
        return [first]
    }

    static var activeID: UUID? {
        UserDefaults.standard.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
    }

    static func active() -> FormatProfile? {
        let list = all()
        return list.first { $0.id == activeID } ?? list.first
    }

    /// Enregistre les profils et rend actif `active` (sa mise en forme devient celle de toutes les consignes).
    static func save(_ list: [FormatProfile], active: UUID?) {
        if let d = try? JSONEncoder().encode(list), let s = String(data: d, encoding: .utf8) {
            UserDefaults.standard.set(s, forKey: listKey)
        }
        let chosen = list.first { $0.id == active } ?? list.first
        if let chosen {
            UserDefaults.standard.set(chosen.id.uuidString, forKey: activeKey)
            chosen.prefs.save()
        }
    }

    static func activate(_ id: UUID, forSubject subject: UUID? = nil) {
        save(all(), active: id)
        if let subject {
            var map = UserDefaults.standard.dictionary(forKey: bySubjectKey) as? [String: String] ?? [:]
            map[subject.uuidString] = id.uuidString
            UserDefaults.standard.set(map, forKey: bySubjectKey)
        }
    }

    /// Le profil retenu pour une matière, s'il y en a un.
    static func forSubject(_ subject: UUID?) -> UUID? {
        guard let subject, let map = UserDefaults.standard.dictionary(forKey: bySubjectKey) as? [String: String],
              let s = map[subject.uuidString], let id = UUID(uuidString: s), all().contains(where: { $0.id == id }) else { return nil }
        return id
    }
}

// MARK: - Couleurs

extension NSColor {
    convenience init(hexString: String) {
        let h = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - Fenêtre « Mise en forme » : une seule page, tout visible (proposition 122)

struct FormatSheet: View {
    /// Matière du cours ouvert : le profil choisi lui sera associé.
    var subject: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var profiles = FormatProfiles.all()
    @State private var selected = FormatProfiles.active()?.id ?? UUID()
    @State private var f = FormatProfiles.active()?.prefs ?? FormatPrefs.current
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var dragging: UUID?
    @State private var levelToDelete: UUID?
    /// Le plan se replie (il prend de la place quand il a beaucoup de niveaux).
    @AppStorage("ai.formatPlanOpen") private var planOpen = false

    private var name: Binding<String> {
        Binding(get: { profiles.first { $0.id == selected }?.name ?? "" },
                set: { v in if let i = profiles.firstIndex(where: { $0.id == selected }) { profiles[i].name = v } })
    }

    /// Garde les changements du profil affiché avant d'en changer.
    private func keep() {
        if let i = profiles.firstIndex(where: { $0.id == selected }) { profiles[i].prefs = f }
    }

    private func show(_ id: UUID) {
        keep()
        selected = id
        f = profiles.first { $0.id == id }?.prefs ?? .defaults
        renaming = false
    }

    var body: some View {
        VStack(spacing: 0) {
            header.uiPadding(.horizontal, 18).uiPadding(.vertical, 12)
            Rectangle().fill(Color.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    rulesSection
                    planSection
                    textRow
                }
                .uiPadding(.horizontal, 18)
                .uiPadding(.vertical, 14)
                .disabled(!f.enabled)
                .opacity(f.enabled ? 1 : 0.5)
            }
            .frame(maxHeight: 600)
            Rectangle().fill(Color.line).frame(height: 1)
            footer.uiPadding(.horizontal, 18).uiPadding(.vertical, 12)
        }
        .uiFrame(width: 780)
        .confirmationDialog("Supprimer le profil « \(name.wrappedValue) » ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) {
                profiles.removeAll { $0.id == selected }
                if let first = profiles.first { selected = first.id; f = first.prefs }
            }
            Button("Annuler", role: .cancel) {}
        }
        .confirmationDialog("Supprimer le niveau \((f.levels.firstIndex { $0.id == levelToDelete } ?? 0) + 1) du plan ?",
                            isPresented: Binding(get: { levelToDelete != nil }, set: { if !$0 { levelToDelete = nil } })) {
            Button("Supprimer", role: .destructive) {
                f.levels.removeAll { $0.id == levelToDelete }
                levelToDelete = nil
            }
            Button("Annuler", role: .cancel) { levelToDelete = nil }
        }
    }

    static func pt(_ v: Double) -> String { (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")) + " pt" }

    // MARK: en-tête et pied

    private var header: some View {
        HStack(spacing: 8) {
            Text("Mise en forme").uiFont(16, weight: .bold)
            Spacer(minLength: 12)
            if renaming {
                TextField("Nom du profil", text: name).modifier(FieldBox()).uiFrame(width: 200)
                    .onSubmit { renaming = false }
                Button("OK") { renaming = false }.buttonStyle(OutlineButton(compact: true))
            } else {
                ToolMenu(icon: "paintbrush", title: "Profil : " + name.wrappedValue) {
                    ForEach(profiles) { p in Button((p.id == selected ? "✓ " : "") + p.name) { show(p.id) } }
                    Divider()
                    Button("Dupliquer ce profil") {
                        keep()
                        let p = FormatProfile(name: name.wrappedValue + " (copie)", prefs: f)
                        profiles.append(p); selected = p.id
                    }
                    Menu("Repartir de…") {
                        Button("Coloré (par défaut)") { f = .defaults }
                        Button("Sobre, en noir et blanc") { f = .sober }
                    }
                    if profiles.count > 1 {
                        Divider()
                        Button("Supprimer ce profil…", role: .destructive) { confirmDelete = true }
                    }
                }
                TextLink(title: "Renommer") { renaming = true }
                TextLink(title: "Nouveau") {
                    keep()
                    let p = FormatProfile(name: "Nouveau profil", prefs: .defaults)
                    profiles.append(p); selected = p.id; f = p.prefs; renaming = true
                }
            }
            Toggle("Appliquer", isOn: $f.enabled).toggleStyle(.switch).controlSize(.small).uiFont(12)
                .uiPadding(.leading, 6)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("S'applique dans Plume et quand tu copies vers Word ou Pages.").uiFont(11.5).foregroundStyle(.secondary)
            Spacer()
            Button("Annuler") { dismiss() }.buttonStyle(OutlineButton(compact: true)).keyboardShortcut(.cancelAction)
            Button("Enregistrer et utiliser") {
                keep()
                FormatProfiles.save(profiles, active: selected)
                FormatProfiles.activate(selected, forSubject: subject)
                dismiss()
            }
            .buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
        }
    }

    private func title(_ t: String, _ hint: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(t).uiFont(13, weight: .semibold)
            Text(hint).uiFont(11.5).foregroundStyle(.secondary)
        }
    }

    private func colHead(_ t: String, _ w: CGFloat) -> some View {
        Text(t).uiFont(10.5).foregroundStyle(.secondary).lineLimit(1).uiFrame(width: w)
    }

    /// Les colonnes communes : surligné, encadré, souligné, couleur, G I.
    private var styleHeads: some View {
        HStack(spacing: 6) {
            colHead("Surl.", 28); colHead("Cadre", 28); colHead("Soul.", 28); colHead("Coul.", 28); colHead("G  I", 53)
        }
    }

    // MARK: dans le texte

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            title("Dans le texte", "ce que l'IA doit repérer, et comment l'afficher")
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                styleHeads
                Color.clear.uiFrame(width: 28, height: 1)
            }
            ForEach($f.rules) { $r in
                HStack(spacing: 6) {
                    TextField("ce qu'il faut repérer (ex. les définitions)", text: $r.what).modifier(FieldBox())
                    ColorChoice(hex: $r.highlight, kind: .highlight)
                    ColorChoice(hex: $r.box, kind: .box)
                    UnderlineToggle(on: $r.underline)
                    ColorChoice(hex: $r.color, kind: .text)
                    BoldItalic(bold: $r.bold, italic: $r.italic)
                    RemoveButton { f.rules.removeAll { $0.id == r.id } }
                }
            }
            AddButton(title: "Ajouter une règle") { f.rules.append(.init(what: "")) }
        }
    }

    // MARK: plan : on glisse ⋮⋮ pour réordonner ; un titre se règle comme une règle

    private var planSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { planOpen.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "chevron.right").uiFont(10.5, weight: .semibold).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(planOpen ? 90 : 0)).uiFrame(width: 12)
                    Text("Plan").uiFont(13, weight: .semibold)
                    Text(planOpen ? "glisse ≡ pour réordonner"
                         : "\(f.levels.count) niveau\(f.levels.count > 1 ? "x" : "") · " + f.levels.map { $0.numbering }.joined(separator: "  "))
                        .uiFont(11.5).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if planOpen { planBody }
        }
    }

    private var planBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Color.clear.uiFrame(width: 16, height: 1)
                colHead("Numéro", 96)
                styleHeads
                colHead("Taille", 96)
                Spacer(minLength: 0)
            }
            ForEach($f.levels) { $l in
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal")
                        .uiFont(12).foregroundStyle(.tertiary)
                        .uiFrame(width: 16, height: 28)
                        .contentShape(Rectangle())
                        .help("Glisse pour changer l'ordre")
                        .onDrag {
                            dragging = l.id
                            return NSItemProvider(object: l.id.uuidString as NSString)
                        }
                    NumberingField(text: $l.numbering, width: 96)
                    ColorChoice(hex: $l.highlight, kind: .highlight)
                    ColorChoice(hex: $l.box, kind: .box)
                    UnderlineToggle(on: $l.underline)
                    ColorChoice(hex: Binding(get: { l.color }, set: { $l.wrappedValue.color = $0 ?? "#16181D" }), kind: .text, allowsNone: false)
                    BoldItalic(bold: $l.bold, italic: $l.italic)
                    SizeField(value: $l.size).uiFrame(width: 96)
                    Spacer(minLength: 0)
                    if f.levels.count > 1 { RemoveButton { levelToDelete = l.id } }
                }
                .opacity(dragging == l.id ? 0.4 : 1)
                .onDrop(of: [.text], delegate: LevelDrop(target: l.id, levels: $f.levels, dragging: $dragging))
            }
            AddButton(title: "Ajouter un niveau") {
                let last = f.levels.last
                f.levels.append(.init(numbering: "—", color: last?.color ?? "#16181D", bold: false,
                                      font: f.bodyFont, size: max(f.bodySize, (last?.size ?? 12) - 0.5)))
            }
            TextField("Précisions (ex. « deux parties, deux sous-parties », « une introduction »)", text: $f.details)
                .modifier(FieldBox())
        }
    }

    // MARK: texte : tout sur une ligne

    private var textRow: some View {
        HStack(spacing: 8) {
            Text("Texte").uiFont(13, weight: .semibold).uiPadding(.trailing, 4)
            FontMenu(family: $f.bodyFont).uiMaxWidth(170, alignment: .leading).fixedSize()
            SizeField(value: $f.bodySize)
            Text("Interligne").uiFont(11.5).foregroundStyle(.secondary).uiPadding(.leading, 4)
            ToolMenu(title: FormatPrefs.spacings.first { $0.0 == f.lineSpacing }?.1 ?? String(f.lineSpacing)) {
                ForEach(FormatPrefs.spacings, id: \.0) { s in Button(s.1) { f.lineSpacing = s.0 } }
            }
            .fixedSize()
            Segments(options: ["Gauche", "Justifié"], selection: Binding(get: { f.justify ? "Justifié" : "Gauche" },
                                                                          set: { f.justify = $0 == "Justifié" }))
            Text("Puces").uiFont(11.5).foregroundStyle(.secondary).uiPadding(.leading, 4)
            Segments(options: FormatPrefs.bullets, selection: $f.bullet, cell: 26)
            Spacer(minLength: 0)
        }
        .uiPadding(.top, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}

/// Réordonne les niveaux pendant qu'on glisse.
struct LevelDrop: DropDelegate {
    let target: UUID
    @Binding var levels: [FormatPrefs.Level]
    @Binding var dragging: UUID?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target,
              let from = levels.firstIndex(where: { $0.id == d }),
              let to = levels.firstIndex(where: { $0.id == target }) else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            levels.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

/// Petit bouton texte (« Renommer », « Nouveau »).
struct TextLink: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).uiFont(12).foregroundStyle(.secondary)
                .uiPadding(.horizontal, 6).uiHeight(28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .hoverFill(RoundedRectangle(cornerRadius: 7))
    }
}

/// Une couleur facultative : surlignage (bande de couleur), cadre (contour), ou couleur du texte (« A »).
/// Vide : un trait barré (surlignage), un cadre en pointillés, ou « A » de la couleur du texte.
struct ColorChoice: View {
    enum Kind { case highlight, box, text }
    @Binding var hex: String?
    let kind: Kind
    var allowsNone = true
    @State private var open = false

    private var palette: [String] { kind == .highlight ? Swatch.light + Swatch.strong : Swatch.strong + Swatch.light }
    private var help: String { kind == .highlight ? "Surligner" : kind == .box ? "Encadrer" : "Couleur du texte" }
    private var noneTitle: String { kind == .highlight ? "Pas de surlignage" : kind == .box ? "Pas de cadre" : "Couleur du texte" }

    var body: some View {
        Button { open.toggle() } label: {
            ZStack {
                switch kind {
                case .highlight:
                    if let hex { RoundedRectangle(cornerRadius: 2).fill(Color(hex: hex)).uiFrame(width: 16, height: 9) }
                    else { Rectangle().fill(Color.secondary.opacity(0.45)).frame(height: 1).uiFrame(width: 14).rotationEffect(.degrees(-35)) }
                case .box:
                    if let hex { RoundedRectangle(cornerRadius: 2).stroke(Color(hex: hex), lineWidth: 1.6).uiFrame(width: 14, height: 11) }
                    else { RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).uiFrame(width: 14, height: 11) }
                case .text:
                    Text("A").uiFont(13, weight: .bold).foregroundStyle(hex.map { Color(hex: $0) } ?? Color.primary)
                }
            }
            .uiFrame(width: 28, height: 28)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if allowsNone {
                    Button { hex = nil; open = false } label: {
                        Label(noneTitle, systemImage: hex == nil ? "checkmark" : "circle.slash").font(.system(size: 12))
                    }
                    .buttonStyle(PressStyle())
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 8), spacing: 6) {
                    ForEach(palette, id: \.self) { c in
                        let on = c.uppercased() == hex?.uppercased()
                        Button { hex = c; open = false } label: {
                            RoundedRectangle(cornerRadius: 5).fill(Color(hex: c))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(on ? Color.primary : Color.primary.opacity(0.12), lineWidth: on ? 2 : 1))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                ColorPicker("Autre couleur…", selection: Binding(get: { Color(hex: hex ?? "#16181D") }, set: { hex = $0.hexString }), supportsOpacity: false)
                    .font(.system(size: 12))
            }
            .padding(12)
        }
    }
}

/// Souligné : un bouton « S », 28 × 28.
struct UnderlineToggle: View {
    @Binding var on: Bool
    var body: some View {
        Button { on.toggle() } label: {
            Text("S").underline().uiFont(12)
                .foregroundStyle(on ? Color.page : Color.secondary)
                .uiFrame(width: 28, height: 28)
                .background(on ? Color.primary : Color.page, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help("Souligner")
    }
}

/// Gras / italique : deux boutons collés.
struct BoldItalic: View {
    @Binding var bold: Bool
    @Binding var italic: Bool
    var body: some View {
        StyleToggles(bold: $bold, italic: $italic, underline: .constant(false), showsUnderline: false)
    }
}

/// Choix parmi quelques options, en boutons collés (« Gauche | Justifié », « • – ▸ ○ »).
struct Segments: View {
    let options: [String]
    @Binding var selection: String
    var cell: CGFloat? = nil
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                if i > 0 { Rectangle().fill(Color.line).frame(width: 1) }
                Button { selection = o } label: {
                    label(o)
                        .foregroundStyle(selection == o ? Color.page : Color.primary)
                        .background(selection == o ? Color.primary : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .uiHeight(28)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
        .fixedSize(horizontal: true, vertical: false)
    }
    @ViewBuilder private func label(_ o: String) -> some View {
        if let cell { Text(o).uiFont(12).uiFrame(width: cell, height: 28) }
        else { Text(o).uiFont(12).uiPadding(.horizontal, 9).uiFrame(height: 28) }
    }
}

// MARK: - Contrôles de la fenêtre : tous de 28 de haut, même cadre, même police

/// Champ de texte : même hauteur et même cadre que les boutons.
struct FieldBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .uiFont(12.5)
            .uiPadding(.horizontal, 9)
            .uiHeight(28)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
    }
}

struct RemoveButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").uiFont(10.5, weight: .semibold)
                .foregroundStyle(.secondary)
                .uiFrame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .hoverFill(RoundedRectangle(cornerRadius: 7))
        .help("Retirer")
    }
}

struct AddButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus").uiFont(12.5).foregroundStyle(.secondary)
                .uiHeight(28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Pastille de couleur : un clic ouvre une palette, et « Autre couleur… ».
struct Swatch: View {
    @Binding var hex: String
    var palette: [String] = Swatch.strong
    static let strong = ["#16181D", "#1E3A8A", "#2563EB", "#047857", "#B91C1C", "#C2410C", "#7C3AED", "#6B7280"]
    static let light = ["#FDE68A", "#BBF7D0", "#BFDBFE", "#FBCFE8", "#FED7AA", "#DDD6FE", "#E5E7EB", "#A7F3D0"]
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            RoundedRectangle(cornerRadius: 4).fill(Color(hex: hex))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.15)))
                .uiFrame(width: 16, height: 16)
                .uiFrame(width: 28, height: 28)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 8), spacing: 6) {
                    ForEach(Swatch.strong + Swatch.light, id: \.self) { c in
                        Button { hex = c; open = false } label: {
                            RoundedRectangle(cornerRadius: 5).fill(Color(hex: c))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(c.uppercased() == hex.uppercased() ? Color.primary : Color.primary.opacity(0.12),
                                                                              lineWidth: c.uppercased() == hex.uppercased() ? 2 : 1))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                ColorPicker("Autre couleur…", selection: Binding(get: { Color(hex: hex) }, set: { hex = $0.hexString }), supportsOpacity: false)
                    .font(.system(size: 12))
            }
            .padding(12)
        }
    }
}

/// Numérotation libre, avec des idées dans un petit menu.
struct NumberingField: View {
    @Binding var text: String
    var width: CGFloat = 130
    var body: some View {
        HStack(spacing: 0) {
            TextField("ex. Titre 1 –", text: $text).textFieldStyle(.plain).uiFont(12.5)
            Menu {
                ForEach(FormatPrefs.numberings, id: \.self) { n in Button(n) { text = n } }
            } label: {
                Image(systemName: "chevron.down").uiFont(9.5, weight: .semibold).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Idées de numérotation")
        }
        .uiPadding(.horizontal, 9)
        .uiHeight(28)
        .uiFrame(width: width)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
    }
}

/// Gras / italique / souligné : un groupe de trois boutons, 28 de haut.
struct StyleToggles: View {
    @Binding var bold: Bool
    @Binding var italic: Bool
    @Binding var underline: Bool
    var showsUnderline = true
    var body: some View {
        HStack(spacing: 0) {
            one("G", $bold, help: "Gras") { $0.bold() }
            Rectangle().fill(Color.line).frame(width: 1)
            one("I", $italic, help: "Italique") { $0.italic() }
            if showsUnderline {
                Rectangle().fill(Color.line).frame(width: 1)
                one("S", $underline, help: "Souligné") { $0.underline() }
            }
        }
        .uiHeight(28)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
        .fixedSize(horizontal: true, vertical: false)
    }
    private func one(_ t: String, _ on: Binding<Bool>, help: String, _ style: @escaping (Text) -> Text) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            style(Text(t)).uiFont(12)
                .foregroundStyle(on.wrappedValue ? Color.page : Color.primary)
                .uiFrame(width: 26, height: 28)
                .background(on.wrappedValue ? Color.primary : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}

/// Choix de la police (même style que les autres menus) : les tiennes, les courantes, toutes, et « Ajouter une police… ».
struct FontMenu: View {
    @Binding var family: String
    @State private var refresh = 0
    private static let common = ["Helvetica Neue", "Arial", "Calibri", "Times New Roman", "Georgia", "Garamond",
                                 "Avenir Next", "Verdana", "Palatino", "Baskerville", "Futura", "Menlo"]
    var body: some View {
        let _ = refresh
        let all = NSFontManager.shared.availableFontFamilies.sorted()
        let mine = UserFonts.families()
        ToolMenu(title: family) {
            if !mine.isEmpty {
                Section("Mes polices") { ForEach(mine, id: \.self) { f in Button(f) { family = f } } }
            }
            Section("Courantes") {
                ForEach(Self.common.filter { all.contains($0) && !mine.contains($0) }, id: \.self) { f in Button(f) { family = f } }
            }
            Menu("Toutes les polices du Mac") {
                ForEach(all.filter { !Self.common.contains($0) && !mine.contains($0) }, id: \.self) { f in Button(f) { family = f } }
            }
            Divider()
            Button("Ajouter une police (.ttf, .otf)…") {
                if let fam = UserFonts.importFont() { family = fam; refresh += 1 }
            }
        }
    }
}

/// Polices ajoutées par l'utilisateur : copiées dans le dossier de Plume et chargées à chaque lancement.
enum UserFonts {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Plume/Polices", isDirectory: true)
    }

    /// Charge les polices ajoutées (au lancement).
    static func registerAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where ["ttf", "otf", "ttc"].contains(f.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }

    /// Les familles des polices ajoutées.
    static func families() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out = Set<String>()
        for f in files {
            guard let descs = CTFontManagerCreateFontDescriptorsFromURL(f as CFURL) as? [CTFontDescriptor] else { continue }
            for d in descs {
                if let fam = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String { out.insert(fam) }
            }
        }
        return out.sorted()
    }

    /// Choisir un fichier de police, le copier et le charger ; renvoie sa famille.
    @MainActor
    static func importFont() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.font]
        panel.allowsMultipleSelection = true
        panel.message = "Choisis les fichiers de la police (.ttf, .otf ou .ttc) : normal, gras, italique, gras italique… (⌘ pour en choisir plusieurs)"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var family: String?
        for src in panel.urls {
            let dest = folder.appendingPathComponent(src.lastPathComponent)
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.copyItem(at: src, to: dest)
                CTFontManagerRegisterFontsForURL(dest as CFURL, .process, nil)
            }
            if family == nil, let descs = CTFontManagerCreateFontDescriptorsFromURL(dest as CFURL) as? [CTFontDescriptor], let d = descs.first {
                family = CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String
            }
        }
        return family
    }
}

/// Taille de police, en points : « −  12 pt  + », 28 de haut.
struct SizeField: View {
    @Binding var value: Double
    var body: some View {
        HStack(spacing: 0) {
            step("minus") { value = max(6, value - 0.5) }
            TextField("", value: $value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .uiFont(12.5)
                .uiFrame(width: 30)
            Text("pt").uiFont(12).foregroundStyle(.secondary).uiPadding(.leading, 3)
            step("plus") { value = min(72, value + 0.5) }
        }
        .uiHeight(28)
        .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
        .fixedSize(horizontal: true, vertical: false)
    }
    private func step(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).uiFont(9.5, weight: .bold).foregroundStyle(.secondary)
                .uiFrame(width: 24, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}
