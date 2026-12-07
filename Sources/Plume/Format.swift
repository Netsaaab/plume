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
    var underlines: [String]
    var elements: [Element]
    var levels: [Level]
    var bodyFont: String
    var bodySize: Double
    var intro = false
    var conclusion = false
    var announce = false
    var transitions = false
    var questions = false
    var twoByTwo = false
    var details = ""

    static let key = "ai.format"

    static let numberings = ["I. II. III.", "A. B. C.", "1. 2. 3.", "a) b) c)", "1.1 1.2 1.3", "1° 2° 3°",
                             "Partie 1, Partie 2", "Chapitre 1, Chapitre 2", "Tiret —", "Puce •", "Sans numéro"]

    static var defaults: FormatPrefs {
        FormatPrefs(
            highlights: [Mark(what: "les définitions", color: "#FDE68A")],
            underlines: [],
            elements: [Element(name: "Définitions", color: "#16181D", bold: true),
                       Element(name: "Exemples", color: "#047857", italic: true),
                       Element(name: "Citations", color: "#6B7280", italic: true)],
            levels: [Level(numbering: "I. II. III.", color: "#1E3A8A", font: "Helvetica Neue", size: 16),
                     Level(numbering: "A. B. C.", color: "#1E3A8A", font: "Helvetica Neue", size: 14),
                     Level(numbering: "1. 2. 3.", color: "#16181D", font: "Helvetica Neue", size: 12.5),
                     Level(numbering: "a) b) c)", color: "#16181D", bold: false, italic: true, font: "Helvetica Neue", size: 12)],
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
    var activeUnderlines: [String] { underlines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }
    var activeElements: [Element] { elements.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// Ce qui s'ajoute à la consigne envoyée à l'IA.
    var prompt: String {
        guard enabled else { return "" }
        var lines: [String] = []
        if !levels.isEmpty {
            let marks = ["#", "##", "###", "####", "#####", "######"]
            let plan = levels.prefix(6).enumerated().map { i, l in
                "niveau \(i + 1) (titre « \(marks[i]) ») : \(l.numbering == "Sans numéro" ? "sans numérotation" : "numérotation « \(l.numbering) »")"
            }.joined(separator: " ; ")
            lines.append("- Plan en titres Markdown, au plus \(levels.count) niveau\(levels.count > 1 ? "x" : "") : \(plan). Écris la numérotation au début de chaque titre.")
        }
        let d = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !d.isEmpty { lines.append("- Précisions sur le plan : \(d)") }
        for (i, m) in activeHighlights.enumerated() {
            lines.append("- Entoure \(m.what) avec <mark n=\"\(i + 1)\">…</mark>.")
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

    /// Le style d'un titre de niveau `n` (1 = le plus haut), s'il est réglé.
    func level(_ n: Int) -> Level? {
        guard enabled, n >= 1, n <= levels.count else { return nil }
        return levels[n - 1]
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
    @Environment(\.dismiss) private var dismiss
    @State private var f = FormatPrefs.current
    @State private var open: Set<String> = ["Plan"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Mise en forme").uiFont(18, weight: .bold)
                Spacer()
                ToolMenu(title: "Modèles") {
                    Button("Coloré (par défaut)") { f = .defaults }
                    Button("Sobre, en noir et blanc") { f = .sober }
                }
                Toggle("Appliquer", isOn: $f.enabled).toggleStyle(.switch).controlSize(.small).uiFont(12.5)
            }
            Text("Ajoutée à toutes les mises en page IA. Les couleurs, polices et tailles s'appliquent dans Plume et quand tu copies vers Word ou Pages.")
                .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section("Surligner", summary: f.activeHighlights.isEmpty ? "rien" : "\(f.activeHighlights.count) couleur\(f.activeHighlights.count > 1 ? "s" : "")") { highlights }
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
                Button("Enregistrer") { f.save(); dismiss() }.buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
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
                    Picker("", selection: $l.numbering) {
                        ForEach(FormatPrefs.numberings, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().uiFrame(width: 130)
                    colorWell($l.color)
                    StyleToggles(bold: $l.bold, italic: $l.italic, underline: $l.underline)
                    SizeField(value: $l.size)
                }
            }
            HStack(spacing: 14) {
                add("Ajouter un niveau") {
                    let last = f.levels.last
                    f.levels.append(.init(numbering: "Tiret —", color: last?.color ?? "#16181D", bold: false,
                                          font: last?.font ?? f.bodyFont, size: max(f.bodySize, (last?.size ?? 12) - 0.5)))
                }
                if f.levels.count > 1 { add("Retirer le dernier", systemImage: "minus") { f.levels.removeLast() } }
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
            let n = f.levels[i].numbering
            let first = n.components(separatedBy: " ").first ?? ""
            switch n {
            case "Sans numéro": return ""
            case "Tiret —": return "— "
            case "Puce •": return "• "
            case "Partie 1, Partie 2": return "Partie \(k) – "
            case "Chapitre 1, Chapitre 2": return "Chapitre \(k) – "
            default:
                let roman = ["I", "II", "III"], upper = ["A", "B", "C"], lower = ["a", "b", "c"]
                if first.hasPrefix("I") { return roman[k - 1] + ". " }
                if first.hasPrefix("A") { return upper[k - 1] + ". " }
                if first.hasPrefix("a") { return lower[k - 1] + ") " }
                if first.hasPrefix("1.1") { return "1.\(k) " }
                if first.hasPrefix("1°") { return "\(k)° " }
                return "\(k). "
            }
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
