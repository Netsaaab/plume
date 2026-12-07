import AppKit
import CoreText
import UniformTypeIdentifiers
import SwiftUI

/// Mise en forme choisie par l'utilisateur, ajoutée à toutes les consignes de mise en page IA :
/// surlignages (une couleur par chose), soulignement, couleurs et styles des éléments, plan (niveau par niveau),
/// police et taille du texte. L'IA marque le texte ; Plume applique les vraies couleurs et polices
/// à l'écran et quand on copie vers Word ou Pages.
struct FormatPrefs: Codable, Equatable {
    struct Mark: Codable, Equatable, Identifiable {
        var id = UUID()
        var what: String
        var color: String
    }
    struct Element: Codable, Equatable, Identifiable {
        var id = UUID()
        var name: String
        var color: String
        var bold = false
        var italic = false
        var underline = false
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
    }

    var enabled = true
    var highlights: [Mark]
    /// Ce qu'il faut encadrer, avec la couleur du cadre.
    var boxes: [Mark] = []
    var underlines: [String]
    var elements: [Element]
    var levels: [Level]
    var bodyFont: String
    var bodySize: Double
    var details = ""

    static let key = "ai.format"

    init(enabled: Bool = true, highlights: [Mark], boxes: [Mark] = [], underlines: [String], elements: [Element], levels: [Level],
         bodyFont: String, bodySize: Double, details: String = "") {
        self.enabled = enabled; self.highlights = highlights; self.boxes = boxes; self.underlines = underlines
        self.elements = elements; self.levels = levels; self.bodyFont = bodyFont; self.bodySize = bodySize; self.details = details
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FormatPrefs.defaults
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        highlights = try c.decodeIfPresent([Mark].self, forKey: .highlights) ?? d.highlights
        boxes = try c.decodeIfPresent([Mark].self, forKey: .boxes) ?? []
        underlines = try c.decodeIfPresent([String].self, forKey: .underlines) ?? []
        elements = try c.decodeIfPresent([Element].self, forKey: .elements) ?? d.elements
        levels = try c.decodeIfPresent([Level].self, forKey: .levels) ?? d.levels
        bodyFont = try c.decodeIfPresent(String.self, forKey: .bodyFont) ?? d.bodyFont
        bodySize = try c.decodeIfPresent(Double.self, forKey: .bodySize) ?? d.bodySize
        details = try c.decodeIfPresent(String.self, forKey: .details) ?? ""
    }

    static let numberings = ["I.", "A.", "1.", "a)", "1.1", "1°", "§ 1.", "Partie 1 –", "Titre 1 –", "Chapitre 1 –", "—", "•", "Sans numéro"]

    static var defaults: FormatPrefs {
        FormatPrefs(
            highlights: [Mark(what: "les définitions", color: "#FDE68A")],
            underlines: [],
            elements: [Element(name: "Définitions", color: "#16181D", bold: true),
                       Element(name: "Exemples", color: "#047857", italic: true),
                       Element(name: "Citations", color: "#6B7280", italic: true)],
            levels: [Level(numbering: "I.", color: "#1E3A8A", font: "Helvetica Neue", size: 16),
                     Level(numbering: "A.", color: "#1E3A8A", font: "Helvetica Neue", size: 14),
                     Level(numbering: "1.", color: "#16181D", font: "Helvetica Neue", size: 12.5),
                     Level(numbering: "a)", color: "#16181D", bold: false, italic: true, font: "Helvetica Neue", size: 12)],
            bodyFont: "Helvetica Neue", bodySize: 12)
    }

    /// Sobre : noir et blanc, sans surlignage.
    static var sober: FormatPrefs {
        var f = defaults
        f.highlights = []
        f.elements = [Element(name: "Définitions", color: "#000000", bold: true),
                      Element(name: "Exemples", color: "#000000", italic: true)]
        for i in f.levels.indices { f.levels[i].color = "#000000" }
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

    var activeHighlights: [Mark] { highlights.filter { !$0.what.trimmingCharacters(in: .whitespaces).isEmpty } }
    var activeBoxes: [Mark] { boxes.filter { !$0.what.trimmingCharacters(in: .whitespaces).isEmpty } }
    var activeUnderlines: [String] { underlines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    var activeElements: [Element] { elements.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// Ce qui s'ajoute à la consigne envoyée à l'IA.
    var prompt: String {
        guard enabled else { return "" }
        var lines: [String] = []
        if !levels.isEmpty {
            let marks = ["#", "##", "###", "####", "#####", "######"]
            let plan = levels.prefix(6).enumerated().map { i, l in
                "niveau \(i + 1) (titre « \(marks[i]) ») : \(l.numbering == "Sans numéro" || l.numbering.trimmingCharacters(in: .whitespaces).isEmpty ? "sans numérotation" : "numérotation sur le modèle « \(l.numbering) »")"
            }.joined(separator: " ; ")
            lines.append("- Plan en titres Markdown, au plus \(levels.count) niveau\(levels.count > 1 ? "x" : "") : \(plan). Écris la numérotation au début de chaque titre.")
        }
        let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { lines.append("- Précisions sur le plan : \(d)") }
        for (i, m) in activeHighlights.enumerated() {
            lines.append("- Entoure \(m.what) avec <mark n=\"\(i + 1)\">…</mark>.")
        }
        for (i, b) in activeBoxes.enumerated() {
            lines.append("- Mets \(b.what) dans un paragraphe à part, entouré de <box n=\"\(i + 1)\">…</box>.")
        }
        if !activeUnderlines.isEmpty {
            lines.append("- Entoure \(activeUnderlines.joined(separator: ", ")) avec <u>…</u>.")
        }
        for (i, e) in activeElements.enumerated() {
            lines.append("- Entoure chaque élément du type « \(e.name) » avec <e n=\"\(i + 1)\">…</e>.")
        }
        guard !lines.isEmpty else { return "" }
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

// MARK: - Fenêtre « Mise en forme » (sections repliables)

struct FormatSheet: View {
    /// Matière du cours ouvert : le profil choisi lui sera associé.
    var subject: UUID? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var profiles = FormatProfiles.all()
    @State private var selected = FormatProfiles.active()?.id ?? UUID()
    @State private var f = FormatProfiles.active()?.prefs ?? FormatPrefs.current
    @State private var open: Set<String> = ["Plan"]
    @State private var confirmDelete = false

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
    }

    private var profileBar: some View {
        HStack(spacing: 8) {
            Text("Profil").uiFont(12.5).foregroundStyle(.secondary)
            ToolMenu(icon: "paintbrush", title: profiles.first { $0.id == selected }?.name ?? "Profil") {
                ForEach(profiles) { p in Button((p.id == selected ? "✓ " : "") + p.name) { show(p.id) } }
                Divider()
                Button("Nouveau profil") {
                    keep()
                    let p = FormatProfile(name: "Nouveau profil", prefs: .defaults)
                    profiles.append(p); selected = p.id; f = p.prefs
                }
                Button("Dupliquer ce profil") {
                    keep()
                    let p = FormatProfile(name: (name.wrappedValue) + " (copie)", prefs: f)
                    profiles.append(p); selected = p.id
                }
                if profiles.count > 1 {
                    Button("Supprimer ce profil…", role: .destructive) { confirmDelete = true }
                }
            }
            TextField("Nom du profil", text: name).textFieldStyle(.roundedBorder).uiFont(12.5).uiFrame(width: 200)
            Spacer()
        }
        .confirmationDialog("Supprimer le profil « \(name.wrappedValue) » ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) {
                profiles.removeAll { $0.id == selected }
                if let first = profiles.first { selected = first.id; f = first.prefs }
            }
            Button("Annuler", role: .cancel) {}
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Mise en forme").uiFont(18, weight: .bold)
                Spacer()
                ToolMenu(title: "Partir de…") {
                    Button("Coloré (par défaut)") { f = .defaults }
                    Button("Sobre, en noir et blanc") { f = .sober }
                }
                Toggle("Appliquer", isOn: $f.enabled).toggleStyle(.switch).controlSize(.small).uiFont(12.5)
            }
            profileBar
            Text("Ajoutée à toutes les mises en page IA. Les couleurs, polices et tailles s'appliquent dans Plume et quand tu copies vers Word ou Pages.")
                .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Surligner", summary: f.activeHighlights.isEmpty ? "rien" : "\(f.activeHighlights.count) couleur\(f.activeHighlights.count > 1 ? "s" : "")") { highlights }
                    section("Encadrer", summary: f.activeBoxes.isEmpty ? "rien" : f.activeBoxes.map(\.what).joined(separator: ", ")) { boxes }
                    section("Souligner", summary: f.activeUnderlines.isEmpty ? "rien" : f.activeUnderlines.joined(separator: ", ")) { underlines }
                    section("Couleurs et styles", summary: f.activeElements.map { $0.name.lowercased() }.joined(separator: ", ")) { elements }
                    section("Plan", summary: "\(f.levels.count) niveau\(f.levels.count > 1 ? "x" : "") · " + f.levels.map { $0.numbering.components(separatedBy: " ").first ?? "" }.joined(separator: " ")) { plan }
                    section("Texte", summary: "\(f.bodyFont) · \(Self.pt(f.bodySize))") { body_ }
                }
                .disabled(!f.enabled)
                .opacity(f.enabled ? 1 : 0.5)
            }
            .frame(maxHeight: 400)
            FormatPreview(f: f)
            HStack {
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
        .uiPadding(22)
        .uiFrame(width: 640)
    }

    static func pt(_ v: Double) -> String { (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")) + " pt" }

    // MARK: sections

    private func section<C: View>(_ title: String, summary: String, @ViewBuilder _ content: () -> C) -> some View {
        let isOpen = open.contains(title)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { if isOpen { open.remove(title) } else { open.insert(title) } }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").uiFont(10.5, weight: .semibold).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0)).uiFrame(width: 12)
                    Text(title).uiFont(13.5, weight: .semibold)
                    Spacer()
                    Text(summary).uiFont(12).foregroundStyle(.secondary).lineLimit(1)
                }
                .uiPadding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if isOpen {
                VStack(alignment: .leading, spacing: 8) { content() }
                    .uiPadding(.leading, 20)
                    .uiPadding(.bottom, 12)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($f.highlights) { $m in
                HStack(spacing: 8) {
                    colorWell($m.color)
                    field("ce qu'il faut surligner (ex. les définitions)", $m.what)
                    remove { f.highlights.removeAll { $0.id == m.id } }
                }
            }
            add("Ajouter un surlignage") {
                let palette = ["#FDE68A", "#BBF7D0", "#BFDBFE", "#FBCFE8", "#FED7AA", "#DDD6FE"]
                f.highlights.append(.init(what: "", color: palette[f.highlights.count % palette.count]))
            }
        }
    }

    private var boxes: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($f.boxes) { $m in
                HStack(spacing: 8) {
                    colorWell($m.color)
                    field("ce qu'il faut encadrer (ex. les règles à retenir)", $m.what)
                    remove { f.boxes.removeAll { $0.id == m.id } }
                }
            }
            add("Ajouter un encadrement") {
                f.boxes.append(.init(what: "", color: ["#1E3A8A", "#B91C1C", "#047857", "#6B7280"][f.boxes.count % 4]))
            }
        }
    }

    private var underlines: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(f.underlines.indices, id: \.self) { i in
                HStack(spacing: 8) {
                    field("ce qu'il faut souligner (ex. les mots importants)", Binding(get: { i < f.underlines.count ? f.underlines[i] : "" },
                                                                                   set: { if i < f.underlines.count { f.underlines[i] = $0 } }))
                    remove { if i < f.underlines.count { f.underlines.remove(at: i) } }
                }
            }
            add("Ajouter") { f.underlines.append("") }
        }
    }

    private var elements: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach($f.elements) { $e in
                HStack(spacing: 8) {
                    TextField("Élément", text: $e.name).textFieldStyle(.roundedBorder).uiFrame(width: 150)
                    colorWell($e.color)
                    StyleToggles(bold: $e.bold, italic: $e.italic, underline: $e.underline)
                    Spacer()
                    remove { f.elements.removeAll { $0.id == e.id } }
                }
            }
            add("Autre élément") { f.elements.append(.init(name: "", color: "#16181D")) }
        }
    }

    private var plan: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array($f.levels.enumerated()), id: \.element.id) { i, $l in
                HStack(spacing: 8) {
                    Text("Niveau \(i + 1)").uiFont(12.5).uiFrame(width: 62)
                    // numérotation libre : on l'écrit comme on veut, ou on en choisit une
                    HStack(spacing: 0) {
                        TextField("ex. Titre 1 –", text: $l.numbering).textFieldStyle(.roundedBorder).uiFont(12.5)
                        Menu {
                            ForEach(FormatPrefs.numberings, id: \.self) { n in Button(n) { l.numbering = n } }
                        } label: { Image(systemName: "chevron.down").uiFont(9.5, weight: .semibold) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Idées de numérotation")
                    }
                    .uiFrame(width: 150)
                    colorWell($l.color)
                    StyleToggles(bold: $l.bold, italic: $l.italic, underline: $l.underline)
                    SizeField(value: $l.size)
                    Spacer(minLength: 0)
                    if f.levels.count > 1 { remove { f.levels.removeAll { $0.id == l.id } } }
                }
            }
            add("Ajouter un niveau") {
                let last = f.levels.last
                f.levels.append(.init(numbering: "—", color: last?.color ?? "#16181D", bold: false,
                                      font: f.bodyFont, size: max(f.bodySize, (last?.size ?? 12) - 0.5)))
            }
            field("Précisions sur ton plan (ex. « deux parties, deux sous-parties », « une introduction », « titres courts »)", $f.details)
        }
    }

    private var body_: some View {
        HStack(spacing: 8) {
            Text("Texte courant").uiFont(12.5).frame(width: 100, alignment: .leading)
            FontPicker(family: $f.bodyFont).uiFrame(width: 170)
            SizeField(value: $f.bodySize)
        }
    }

    // MARK: petits éléments

    private func field(_ prompt: String, _ text: Binding<String>) -> some View {
        TextField(prompt, text: text).textFieldStyle(.roundedBorder).uiFont(12.5)
    }

    private func colorWell(_ hex: Binding<String>) -> some View {
        ColorPicker("", selection: Binding(get: { Color(hex: hex.wrappedValue) }, set: { hex.wrappedValue = $0.hexString }),
                    supportsOpacity: false)
            .labelsHidden()
            .uiFrame(width: 34)
    }

    private func remove(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "xmark").uiFont(10.5, weight: .semibold) }
            .buttonStyle(PressStyle()).foregroundStyle(.secondary).help("Retirer")
    }

    private func add(_ title: String, systemImage: String = "plus", action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: systemImage).uiFont(12) }
            .buttonStyle(PressStyle()).foregroundStyle(.secondary)
    }
}

/// Gras / italique / souligné.
struct StyleToggles: View {
    @Binding var bold: Bool
    @Binding var italic: Bool
    @Binding var underline: Bool
    var body: some View {
        HStack(spacing: 3) {
            one("G", $bold) { $0.bold() }
            one("I", $italic) { $0.italic() }
            one("S", $underline) { $0.underline() }
        }
    }
    private func one(_ t: String, _ on: Binding<Bool>, _ style: @escaping (Text) -> Text) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            style(Text(t)).uiFont(11.5)
                .foregroundStyle(on.wrappedValue ? Color.page : Color.primary)
                .uiFrame(width: 22, height: 22)
                .background(on.wrappedValue ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(t == "G" ? "Gras" : t == "I" ? "Italique" : "Souligné")
    }
}

/// Choix de la police : les plus courantes d'abord, celles que tu as ajoutées, puis toutes celles du Mac.
struct FontPicker: View {
    @Binding var family: String
    @State private var refresh = 0
    private static let common = ["Helvetica Neue", "Arial", "Calibri", "Times New Roman", "Georgia", "Garamond",
                                 "Avenir Next", "Verdana", "Palatino", "Baskerville", "Futura", "Menlo"]
    var body: some View {
        let _ = refresh
        let all = NSFontManager.shared.availableFontFamilies.sorted()
        let mine = UserFonts.families()
        HStack(spacing: 6) {
            Picker("", selection: $family) {
                if !mine.isEmpty {
                    Section("Mes polices") { ForEach(mine, id: \.self) { Text($0).tag($0) } }
                }
                Section("Courantes") {
                    ForEach(Self.common.filter { all.contains($0) && !mine.contains($0) }, id: \.self) { Text($0).tag($0) }
                }
                Section("Toutes les polices du Mac") {
                    ForEach(all.filter { !Self.common.contains($0) && !mine.contains($0) }, id: \.self) { Text($0).tag($0) }
                }
            }
            .labelsHidden()
            Button {
                if let fam = UserFonts.importFont() { family = fam; refresh += 1 }
            } label: { Image(systemName: "plus").uiFont(11, weight: .semibold) }
            .buttonStyle(OutlineButton(compact: true))
            .help("Ajouter une police (fichier .ttf, .otf ou .ttc)")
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
        panel.allowsMultipleSelection = false
        panel.message = "Choisis une police (.ttf, .otf ou .ttc)"
        guard panel.runModal() == .OK, let src = panel.url else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(src.lastPathComponent)
        if !FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.copyItem(at: src, to: dest) }
        CTFontManagerRegisterFontsForURL(dest as CFURL, .process, nil)
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(dest as CFURL) as? [CTFontDescriptor],
              let d = descs.first else { return nil }
        return CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String
    }
}

/// Aperçu de la mise en forme, avec un petit cours d'exemple.
struct FormatPreview: View {
    let f: FormatPrefs
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("APERÇU").uiFont(10.5, weight: .bold).foregroundStyle(.secondary)
            SelectableRichText(markdown: sample, size: 12, maxWidth: 560, format: f)
                .uiHeight(170)
                .background(Color.softer, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
        }
    }

    private var sample: String {
        func num(_ i: Int, _ k: Int) -> String {
            guard i < f.levels.count else { return "" }
            return FormatPrefs.number(f.levels[i].numbering, k).map { $0 + " " } ?? ""
        }
        var lines: [String] = []
        let titles = ["La révocation du mandat", "Le principe", "Une liberté d'ordre public", "La révocation ad nutum"]
        for i in 0..<min(f.levels.count, 4) { lines.append(String(repeating: "#", count: i + 1) + " " + num(i, 1) + titles[i]) }
        var body = "La révocation est libre (art. 2004 C. civ.)."
        if let h = f.activeHighlights.first { body = "<mark n=\"1\">La révocation</mark> est libre (art. 2004 C. civ.)."; _ = h }
        if !f.activeUnderlines.isEmpty { body += " Le mandant peut <u>y mettre fin à tout moment</u>." }
        if f.activeElements.count >= 2 { body += " <e n=\"2\">Par exemple, un agent révoqué sans préavis.</e>" }
        if f.activeElements.count >= 1 { body = "<e n=\"1\">Révocation</e> : " + body }
        lines.append(body)
        return lines.joined(separator: "\n")
    }
}

/// Taille de police, en points.
struct SizeField: View {
    @Binding var value: Double
    var body: some View {
        HStack(spacing: 2) {
            TextField("", value: $value, format: .number.precision(.fractionLength(0...1)))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .uiFrame(width: 44)
            Text("pt").uiFont(12).foregroundStyle(.secondary)
            Stepper("", value: $value, in: 6...48, step: 0.5).labelsHidden()
        }
    }
}
