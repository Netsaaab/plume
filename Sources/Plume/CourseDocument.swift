import AppKit

/// Copie du cours mis en page avec sa mise en forme (titres, listes, gras), pour le coller dans son propre
/// document (Word, Pages, Google Docs, Notes…), à la suite du cours précédent.
enum RichText {
    static let bodyFont = "Helvetica Neue"
    /// Couleur choisie par l'utilisateur (mise en forme) : gardée telle quelle dans le document copié.
    static let keepColor = NSAttributedString.Key("plumeKeepColor")

    private static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false, family: String = bodyFont) -> NSFont {
        var f = NSFont(name: family, size: size)
            ?? NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: size)
            ?? NSFont(name: bodyFont, size: size)
            ?? NSFont.systemFont(ofSize: size)
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        if !traits.isEmpty { f = NSFontManager.shared.convert(f, toHaveTrait: traits) }
        return f
    }

    private static func paragraph(before: CGFloat, after: CGFloat, indent: CGFloat = 0, head: CGFloat? = nil,
                                  multiple: CGFloat = 1, align: NSTextAlignment = .natural) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = before
        p.paragraphSpacing = after
        p.lineSpacing = multiple > 1 ? 0 : 2
        p.lineHeightMultiple = multiple
        p.alignment = align
        p.firstLineHeadIndent = head ?? indent
        p.headIndent = indent
        return p
    }

    /// Style d'une portion de texte.
    private struct Look {
        var size: CGFloat
        var family: String
        var bold = false
        var italic = false
        var underline = false
        var color: NSColor? = nil      // nil : couleur du texte
    }

    /// Une ligne : gras (**…**), italique (*…*), et les marques de la mise en forme :
    /// <r n="1">…</r> (la règle n° 1 : surlignée, colorée, soulignée…), et les anciennes balises
    /// <mark n="1">, <u>, <e n="1"> des mises en page faites avant les règles.
    private static func inline(_ text: String, look: Look, style: NSParagraphStyle, fmt: FormatPrefs) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var rest = Substring(text)
        var isBold = false, isItalic = false, isUnder = false
        var rule: FormatPrefs.Rule?
        var buffer = ""
        let rules = fmt.enabled ? fmt.activeRules : []
        let highlighted = rules.filter { $0.highlight != nil }
        let colored = rules.filter { $0.highlight == nil && $0.box == nil }
        func number(_ tag: Substring) -> Int {
            if let r = tag.range(of: #"\d+"#, options: .regularExpression) { return Int(tag[r]) ?? 1 }
            return 1
        }
        func pick(_ list: [FormatPrefs.Rule], _ n: Int) -> FormatPrefs.Rule? {
            n >= 1 && n <= list.count ? list[n - 1] : list.first
        }
        func flush() {
            guard !buffer.isEmpty else { return }
            let e = rule
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font(look.size, bold: look.bold || isBold || (e?.bold ?? false), italic: look.italic || isItalic || (e?.italic ?? false), family: look.family),
                .paragraphStyle: style]
            if let c = e?.color {
                attrs[.foregroundColor] = NSColor(hexString: c)
                attrs[keepColor] = true
            } else if let c = look.color {
                attrs[.foregroundColor] = c
                attrs[keepColor] = true
            } else {
                attrs[.foregroundColor] = NSColor.textColor
            }
            if look.underline || isUnder || (e?.underline ?? false) { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if let h = e?.highlight { attrs[.backgroundColor] = NSColor(hexString: h) }
            out.append(NSAttributedString(string: buffer, attributes: attrs))
            buffer = ""
        }
        while let c = rest.first {
            if c == "<", let close = rest.firstIndex(of: ">") {
                let tag = rest[rest.startIndex...close].lowercased()
                let t = Substring(tag)
                var handled = true
                if t.hasPrefix("<r ") || t == "<r>" { flush(); rule = pick(rules, number(t)) }
                else if t == "</r>" { flush(); rule = nil }
                else if t.hasPrefix("<mark") { flush(); rule = pick(highlighted, number(t)) }
                else if t == "</mark>" { flush(); rule = nil }
                else if t == "<u>" { flush(); isUnder = true }
                else if t == "</u>" { flush(); isUnder = false }
                else if t.hasPrefix("<e ") || t == "<e>" { flush(); rule = pick(colored, number(t)) }
                else if t == "</e>" { flush(); rule = nil }
                else if t == "<b>" || t == "<strong>" { flush(); isBold = true }
                else if t == "</b>" || t == "</strong>" { flush(); isBold = false }
                else if t == "<i>" || t == "<em>" { flush(); isItalic = true }
                else if t == "</i>" || t == "</em>" { flush(); isItalic = false }
                else { handled = false }
                if handled { rest = rest[rest.index(after: close)...]; continue }
            }
            if rest.hasPrefix("**") {
                flush(); isBold.toggle(); rest = rest.dropFirst(2); continue
            }
            if c == "*" {
                // un astérisque isolé (suivi d'une espace) reste du texte
                let next = rest.dropFirst().first
                if isItalic || (next.map { !$0.isWhitespace } ?? false) {
                    flush(); isItalic.toggle(); rest = rest.dropFirst(); continue
                }
            }
            buffer.append(c)
            rest = rest.dropFirst()
        }
        flush()
        return out
    }

    /// Markdown (tel que l'écrivent les IA) → texte mis en forme, avec la mise en forme choisie
    /// (police, tailles, couleurs du plan, surlignages…). `base` : taille du texte à l'écran ;
    /// pour un document (forScreen = false), la taille choisie dans la mise en forme.
    static func attributed(_ markdown: String, demoteFirstTitle: Bool = false, base: CGFloat = 12, forScreen: Bool = false,
                           format: FormatPrefs? = nil) -> NSAttributedString {
        let fmt = format ?? FormatPrefs.current
        let family = fmt.enabled ? fmt.bodyFont : bodyFont
        let body: CGFloat = forScreen ? base : (fmt.enabled ? CGFloat(fmt.bodySize) : base)
        let ratio: CGFloat = forScreen && fmt.enabled ? base / CGFloat(max(fmt.bodySize, 6)) : 1
        let out = NSMutableAttributedString()
        var firstTitleSeen = false
        // interligne et alignement choisis (les titres restent alignés à gauche)
        let mult = CGFloat(fmt.enabled ? max(1, fmt.lineSpacing) : 1)
        let align: NSTextAlignment = fmt.enabled && fmt.justify ? .justified : .natural
        func para(_ before: CGFloat, _ after: CGFloat, indent: CGFloat = 0, head: CGFloat? = nil, title: Bool = false) -> NSParagraphStyle {
            paragraph(before: before, after: after, indent: indent, head: head, multiple: mult, align: title ? .natural : align)
        }
        let bullet = fmt.enabled && !fmt.bullet.isEmpty ? fmt.bullet : "•"
        // encadrements : <box n="1">…</box>, sur une ou plusieurs lignes (un cadre par bloc)
        let rules = fmt.enabled ? fmt.activeRules : []
        let boxRules = rules.filter { $0.box != nil }
        func boxRule(_ n: Int) -> FormatPrefs.Rule? {
            if n >= 1, n <= rules.count, rules[n - 1].box != nil { return rules[n - 1] }
            return n >= 1 && n <= boxRules.count ? boxRules[n - 1] : boxRules.first
        }
        var openBox: Int?
        var block: NSTextTableBlock?
        func boxed(_ a: NSAttributedString, _ b: NSTextTableBlock) -> NSAttributedString {
            let m = NSMutableAttributedString(attributedString: a)
            m.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: m.length)) { v, r, _ in
                let ps = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                ps.textBlocks = [b]
                m.addAttribute(.paragraphStyle, value: ps, range: r)
            }
            return m
        }
        func newBlock(color: NSColor) -> NSTextTableBlock {
            let table = NSTextTable()
            table.numberOfColumns = 1
            table.collapsesBorders = true
            let b = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1, startingColumn: 0, columnSpan: 1)
            b.setBorderColor(color)
            b.setWidth(1, type: .absoluteValueType, for: .border)
            b.setWidth(7, type: .absoluteValueType, for: .padding)
            b.setValue(100, type: .percentageValueType, for: .width)
            return b
        }
        for raw in markdown.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            var thisBox = openBox
            var closes = false
            if let r = line.range(of: #"<box[^>]*>"#, options: [.regularExpression, .caseInsensitive]) {
                let tag = line[r]
                let n = tag.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(tag[$0]) } ?? 1
                line.removeSubrange(r)
                thisBox = n
                openBox = n
                block = nil
            }
            if line.range(of: "</box>", options: .caseInsensitive) != nil {
                line = line.replacingOccurrences(of: "</box>", with: "", options: .caseInsensitive)
                closes = true
            }
            line = line.trimmingCharacters(in: .whitespaces)
            if closes { openBox = nil }
            if line.isEmpty || line.hasPrefix("```") { continue }
            if line == "---" || line == "***" {
                out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: para(4, 4)]))
                continue
            }
            var text = line
            var attr: NSAttributedString
            let plain = Look(size: body, family: family)
            if line.hasPrefix("#") {
                var level = line.prefix { $0 == "#" }.count
                text = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if demoteFirstTitle && level == 1 && !firstTitleSeen { firstTitleSeen = true; continue }
                if demoteFirstTitle { level += 1 }
                let ps = para(level <= 2 ? 14 : 9, 5, title: true)
                if let lv = fmt.level(level) {
                    let look = Look(size: CGFloat(lv.size) * ratio, family: family, bold: lv.bold, italic: lv.italic,
                                    underline: lv.underline, color: NSColor(hexString: lv.color))
                    attr = inline(text, look: look, style: ps, fmt: fmt)
                    // un titre peut être surligné ou encadré, comme une règle
                    if let h = lv.highlight {
                        let m = NSMutableAttributedString(attributedString: attr)
                        m.addAttribute(.backgroundColor, value: NSColor(hexString: h), range: NSRange(location: 0, length: m.length))
                        attr = m
                    }
                    if let b = lv.box, thisBox == nil { attr = boxed(attr, newBlock(color: NSColor(hexString: b))) }
                } else {
                    let size: CGFloat = level <= 1 ? body + 10 : level == 2 ? body + 5 : level == 3 ? body + 2.5 : body + 1
                    attr = inline(text, look: Look(size: size, family: family, bold: true), style: ps, fmt: fmt)
                }
            } else if let r = line.range(of: #"^([-*•+])\s+"#, options: .regularExpression) {
                let depth = CGFloat((raw.prefix { $0 == " " }.count) / 2)
                text = bullet + "\t" + line[r.upperBound...]
                attr = inline(text, look: plain, style: para(0, 3, indent: 18 + depth * 16, head: depth * 16), fmt: fmt)
            } else if let r = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                text = line[..<r.upperBound].trimmingCharacters(in: .whitespaces) + "\t" + line[r.upperBound...]
                attr = inline(text, look: plain, style: para(0, 3, indent: 22, head: 0), fmt: fmt)
            } else if line.hasPrefix(">") {
                text = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                var q = plain; q.italic = true
                attr = inline(text, look: q, style: para(3, 6, indent: 14), fmt: fmt)
            } else {
                attr = inline(text, look: plain, style: para(0, 7), fmt: fmt)
            }
            if let n = thisBox, fmt.enabled {
                let rule = boxRule(n)
                if block == nil { block = newBlock(color: rule?.box.map { NSColor(hexString: $0) } ?? .gray) }
                // le contenu du cadre prend aussi les autres styles de la règle (surligné, couleur, gras…)
                if let rule { attr = restyle(attr, rule) }
                attr = boxed(attr, block!)
            } else {
                block = nil
            }
            if closes { block = nil }
            out.append(attr)
            // la fin de ligne garde le style du paragraphe (sinon un cadre s'arrêterait avant)
            let ps = attr.length > 0 ? attr.attribute(.paragraphStyle, at: attr.length - 1, effectiveRange: nil) : nil
            out.append(NSAttributedString(string: "\n", attributes: ps.map { [.paragraphStyle: $0] } ?? [:]))
        }
        let all = NSRange(location: 0, length: out.length)
        if forScreen {
            // à l'écran en mode sombre, une couleur trop foncée ne se lirait pas : on prend celle du texte
            let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if dark {
                out.enumerateAttribute(.foregroundColor, in: all) { v, r, _ in
                    guard let c = (v as? NSColor)?.usingColorSpace(.sRGB) else { return }
                    let lum = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                    if lum < 0.35 { out.addAttribute(.foregroundColor, value: NSColor.textColor, range: r) }
                }
            }
        } else {
            documentColors(out)
        }
        return out
    }

    /// Applique à tout un paragraphe les styles d'une règle (pour le contenu d'un cadre).
    private static func restyle(_ a: NSAttributedString, _ rule: FormatPrefs.Rule) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: a)
        let all = NSRange(location: 0, length: m.length)
        if let h = rule.highlight { m.addAttribute(.backgroundColor, value: NSColor(hexString: h), range: all) }
        if let c = rule.color { m.addAttribute(.foregroundColor, value: NSColor(hexString: c), range: all); m.addAttribute(keepColor, value: true, range: all) }
        if rule.underline { m.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: all) }
        if rule.bold || rule.italic {
            var traits: NSFontTraitMask = []
            if rule.bold { traits.insert(.boldFontMask) }
            if rule.italic { traits.insert(.italicFontMask) }
            m.enumerateAttribute(.font, in: all) { v, r, _ in
                if let f = v as? NSFont { m.addAttribute(.font, value: NSFontManager.shared.convert(f, toHaveTrait: traits), range: r) }
            }
        }
        return m
    }

    /// Pour un document : texte en noir, sauf les couleurs choisies dans la mise en forme.
    static func documentColors(_ s: NSMutableAttributedString) {
        let all = NSRange(location: 0, length: s.length)
        s.enumerateAttributes(in: all) { attrs, r, _ in
            if attrs[keepColor] == nil {
                let gray = (attrs[.foregroundColor] as? NSColor) == .secondaryLabelColor
                s.addAttribute(.foregroundColor, value: gray ? NSColor.darkGray : NSColor.black, range: r)
            }
        }
    }

    /// Copie le cours mis en forme : il se colle tel quel dans Word, Pages, Google Docs ou Notes.
    static func copy(_ markdown: String) {
        put(attributed(markdown), plain: markdown)
    }

    /// Met un texte mis en forme dans le presse-papiers (RTF, texte noir) et sa version simple.
    static func put(_ a: NSAttributedString, plain: String) {
        let doc = forDocument(a)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let rtf = try? doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]),
           var text = String(data: rtf, encoding: .ascii) ?? String(data: rtf, encoding: .utf8) {
            // espacement avant / après les paragraphes écrit explicitement à 0 (sinon Word ajoute le sien)
            text = text.replacingOccurrences(of: #"\\pard(?![a-z]|\\sa0)"#, with: #"\\pard\\sa0\\sb0"#, options: .regularExpression)
            pb.setData(text.data(using: .ascii) ?? rtf, forType: .rtf)
        } else if let rtf = try? doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(doc.string, forType: .string)
    }

    /// Mise en page pour un document : aucun espacement avant / après les paragraphes,
    /// mais une ligne vide entre deux paragraphes (les éléments d'une liste restent collés).
    static func forDocument(_ a: NSAttributedString) -> NSMutableAttributedString {
        let src = NSMutableAttributedString(attributedString: a)
        documentColors(src)
        let ns = src.string as NSString
        var paragraphs: [NSAttributedString] = []
        var loc = 0
        while loc < ns.length {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var body = r
            if body.length > 0, ns.character(at: body.location + body.length - 1) == 10 { body.length -= 1 }
            let p = src.attributedSubstring(from: body)
            if !p.string.trimmingCharacters(in: .whitespaces).isEmpty { paragraphs.append(p) }
            loc = r.location + max(r.length, 1)
        }
        func isList(_ p: NSAttributedString) -> Bool {
            p.string.range(of: #"^[•–▸○]\t"#, options: .regularExpression) != nil || p.string.range(of: #"^\d+[.)]\t"#, options: .regularExpression) != nil
        }
        func inBox(_ p: NSAttributedString) -> Bool {
            guard p.length > 0, let ps = p.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle else { return false }
            return !ps.textBlocks.isEmpty
        }
        let out = NSMutableAttributedString()
        for (i, p) in paragraphs.enumerated() {
            let m = NSMutableAttributedString(attributedString: p)
            m.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: m.length)) { v, r, _ in
                let ps = ((v as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                ps.paragraphSpacing = 0
                ps.paragraphSpacingBefore = 0
                m.addAttribute(.paragraphStyle, value: ps, range: r)
            }
            out.append(m)
            let style = m.length > 0 ? m.attribute(.paragraphStyle, at: m.length - 1, effectiveRange: nil) : nil
            let attrs: [NSAttributedString.Key: Any] = style.map { [.paragraphStyle: $0] } ?? [:]
            out.append(NSAttributedString(string: "\n", attributes: attrs))
            // une ligne vide entre deux paragraphes (sauf entre deux éléments de liste ou dans un même cadre)
            if i + 1 < paragraphs.count {
                let next = paragraphs[i + 1]
                let together = (isList(p) && isList(next)) || (inBox(p) && inBox(next))
                if !together {
                    var plainStyle: [NSAttributedString.Key: Any] = [:]
                    if let ps = style as? NSParagraphStyle, let c = ps.mutableCopy() as? NSMutableParagraphStyle {
                        c.textBlocks = []
                        plainStyle[.paragraphStyle] = c
                    }
                    if let f = m.attribute(.font, at: max(0, m.length - 1), effectiveRange: nil) { plainStyle[.font] = f }
                    out.append(NSAttributedString(string: "\n", attributes: plainStyle))
                }
            }
        }
        return out
    }

}

extension LibraryStore {
    /// Cours d'un dossier qui ont une mise en page, dans l'ordre où ils ont eu lieu.
    func laidOutCourses(in folderID: UUID) -> [Session] {
        (sessions + archivedSessions)
            .filter { $0.subjectID == folderID && !$0.rewrites.isEmpty }
            .sorted { $0.when < $1.when }
    }
}
