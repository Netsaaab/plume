import AppKit

/// Copie du cours mis au propre avec sa mise en forme (titres, listes, gras), pour le coller dans son propre
/// document (Word, Pages, Google Docs, Notes…), à la suite du cours précédent.
enum RichText {
    static let bodyFont = "Helvetica Neue"
    /// Couleur choisie par l'utilisateur (mise en forme) : gardée telle quelle dans le document copié.
    static let keepColor = NSAttributedString.Key("plumeKeepColor")
    /// Niveau de titre (1 = le plus haut), pour que Word en fasse un vrai « Titre 1 », « Titre 2 »…
    static let headingLevel = NSAttributedString.Key("plumeHeadingLevel")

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

    /// Police importée sans fichier gras ou italique : on imite le gras (contour) et l'italique (inclinaison),
    /// et la copie vers Word demande quand même le gras ou l'italique.
    private static func fakeTraits(_ attrs: inout [NSAttributedString.Key: Any], font f: NSFont, bold: Bool, italic: Bool) {
        let t = f.fontDescriptor.symbolicTraits
        if bold && !t.contains(.bold) { attrs[.strokeWidth] = -3.0 }
        if italic && !t.contains(.italic) { attrs[.obliqueness] = 0.18 }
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
        /// Règles ouvertes, de la plus extérieure à la plus intérieure : leurs styles se cumulent
        /// (un article surligné dans un exemple en italique reste en italique).
        var open: [FormatPrefs.Rule] = []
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
            let wantBold = look.bold || isBold || open.contains { $0.bold }
            let wantItalic = look.italic || isItalic || open.contains { $0.italic }
            let f = font(look.size, bold: wantBold, italic: wantItalic, family: look.family)
            var attrs: [NSAttributedString.Key: Any] = [.font: f, .paragraphStyle: style]
            fakeTraits(&attrs, font: f, bold: wantBold, italic: wantItalic)
            if let c = open.last(where: { $0.color != nil })?.color {
                attrs[.foregroundColor] = NSColor(hexString: c)
                attrs[keepColor] = true
            } else if let c = look.color {
                attrs[.foregroundColor] = c
                attrs[keepColor] = true
            } else {
                attrs[.foregroundColor] = NSColor.textColor
            }
            if look.underline || isUnder || open.contains(where: { $0.underline }) { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if let h = open.last(where: { $0.highlight != nil })?.highlight { attrs[.backgroundColor] = NSColor(hexString: h) }
            out.append(NSAttributedString(string: buffer, attributes: attrs))
            buffer = ""
        }
        while let c = rest.first {
            // caractère échappé par l'IA ou par le bouton « Copier » du site (« 1\. », « \* ») : on garde le caractère seul
            if c == "\\", let n = rest.dropFirst().first, "\\`*_{}[]()#+-.!<>|~\"'".contains(n) {
                buffer.append(n); rest = rest.dropFirst(2); continue
            }
            if c == "<", let close = rest.firstIndex(of: ">") {
                let tag = rest[rest.startIndex...close].lowercased()
                let t = Substring(tag)
                var handled = true
                if t.hasPrefix("<r ") || t == "<r>" { flush(); if let r = pick(rules, number(t)) { open.append(r) } }
                else if t == "</r>" { flush(); if !open.isEmpty { open.removeLast() } }
                else if t.hasPrefix("<mark") { flush(); if let r = pick(highlighted, number(t)) { open.append(r) } }
                else if t == "</mark>" { flush(); if !open.isEmpty { open.removeLast() } }
                else if t == "<u>" { flush(); isUnder = true }
                else if t == "</u>" { flush(); isUnder = false }
                else if t.hasPrefix("<e ") || t == "<e>" { flush(); if let r = pick(colored, number(t)) { open.append(r) } }
                else if t == "</e>" { flush(); if !open.isEmpty { open.removeLast() } }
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
            // un titre écrit en simple paragraphe, numérotation échappée (« 1\. François Gény ») : on le remet au bon niveau du plan
            if !demoteFirstTitle, fmt.enabled, let lv = escapedTitleLevel(line, fmt) {
                line = String(repeating: "#", count: lv) + " " + line.replacingOccurrences(of: #"^(\S+?)\\([.)])"#, with: "$1$2", options: .regularExpression)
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
                let tagged = NSMutableAttributedString(attributedString: attr)
                tagged.addAttribute(headingLevel, value: min(level, 9), range: NSRange(location: 0, length: tagged.length))
                attr = tagged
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
        // à l'écran, la mise en page est sur une page blanche (même en mode sombre) : les couleurs restent celles choisies
        if !forScreen { documentColors(out) }
        return out
    }

    /// « 1\. Titre », « A\. Titre », « II\. Titre » : une ligne courte qui commence par une numérotation échappée
    /// (l'IA ou le site l'a protégée pour qu'elle ne devienne pas une liste). Renvoie le niveau du plan qui a cette numérotation.
    private static func escapedTitleLevel(_ line: String, _ fmt: FormatPrefs) -> Int? {
        guard line.count <= 120, !line.hasSuffix("."), !line.hasSuffix(":"),
              let r = line.range(of: #"^(\d+|[IVX]+|[A-Z]|[a-z])\\[.)]\s+\S"#, options: .regularExpression) else { return nil }
        let mark = String(line[r].prefix { $0 != "\\" })
        func kind(_ s: String) -> String {
            if s.range(of: #"^\d+$"#, options: .regularExpression) != nil { return "1" }
            if s.range(of: #"^[IVX]+$"#, options: .regularExpression) != nil { return "I" }
            if s.range(of: #"^[A-Z]$"#, options: .regularExpression) != nil { return "A" }
            return "a"
        }
        let kinds: [String?] = fmt.levels.map { l in
            let m = l.numbering.trimmingCharacters(in: .whitespaces)
            guard let r2 = m.range(of: #"^(\d+|[IVX]+|[A-Z]|[a-z])[.)]"#, options: .regularExpression) else { return nil }
            return kind(String(m[r2].dropLast()))
        }
        let k = kind(mark)
        if let i = kinds.firstIndex(where: { $0 == k }) { return i + 1 }
        // « I. », « V. », « X. » peuvent aussi être des lettres
        if k == "I", mark.count == 1, let i = kinds.firstIndex(where: { $0 == "A" }) { return i + 1 }
        return nil
    }

    /// Les passages qui contiennent `query` (sans tenir compte des majuscules ni des accents).
    static func ranges(of query: String, in text: String) -> [NSRange] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        let ns = text as NSString
        var out: [NSRange] = []
        var from = 0
        while from < ns.length {
            let r = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: ns.length - from))
            if r.location == NSNotFound { break }
            out.append(r)
            from = NSMaxRange(r)
        }
        return out
    }

    /// Applique à tout un paragraphe les styles d'une règle (pour le contenu d'un cadre).
    private static func restyle(_ a: NSAttributedString, _ rule: FormatPrefs.Rule) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: a)
        let all = NSRange(location: 0, length: m.length)
        // les styles déjà posés à l'intérieur (un mot surligné, une couleur) restent : on complète seulement
        if let h = rule.highlight {
            m.enumerateAttribute(.backgroundColor, in: all) { v, r, _ in
                if v == nil { m.addAttribute(.backgroundColor, value: NSColor(hexString: h), range: r) }
            }
        }
        if let c = rule.color {
            m.enumerateAttribute(keepColor, in: all) { v, r, _ in
                if v == nil { m.addAttribute(.foregroundColor, value: NSColor(hexString: c), range: r); m.addAttribute(keepColor, value: true, range: r) }
            }
        }
        if rule.underline { m.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: all) }
        if rule.bold || rule.italic {
            var traits: NSFontTraitMask = []
            if rule.bold { traits.insert(.boldFontMask) }
            if rule.italic { traits.insert(.italicFontMask) }
            m.enumerateAttribute(.font, in: all) { v, r, _ in
                guard let f = v as? NSFont else { return }
                let nf = NSFontManager.shared.convert(f, toHaveTrait: traits)
                m.addAttribute(.font, value: nf, range: r)
                var extra: [NSAttributedString.Key: Any] = [:]
                fakeTraits(&extra, font: nf, bold: rule.bold, italic: rule.italic)
                if !extra.isEmpty { m.addAttributes(extra, range: r) }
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
        pb.setData(Data(rtf(doc).utf8), forType: .rtf)
        pb.setString(doc.string, forType: .string)
    }

    /// Le RTF écrit par Plume plutôt que par macOS : Word y retrouve le surlignage (trame de caractère), les couleurs,
    /// le souligné, les cadres (bordures de paragraphe), l'interligne, l'alignement et les retraits.
    static func rtf(_ doc: NSAttributedString) -> String {
        var fonts: [String] = []
        var colors: [String] = []
        func fontIndex(_ name: String) -> Int {
            if let i = fonts.firstIndex(of: name) { return i }
            fonts.append(name); return fonts.count - 1
        }
        func colorIndex(_ c: NSColor) -> Int {
            let s = c.usingColorSpace(.sRGB) ?? .black
            func v(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
            let key = "\\red\(v(s.redComponent))\\green\(v(s.greenComponent))\\blue\(v(s.blueComponent));"
            if let i = colors.firstIndex(of: key) { return i + 1 }
            colors.append(key); return colors.count
        }
        func esc(_ s: String) -> String {
            var o = ""
            for u in s.unicodeScalars {
                switch u {
                case "\\": o += "\\\\"
                case "{": o += "\\{"
                case "}": o += "\\}"
                case "\t": o += "\\tab "
                case "\u{2028}": o += "\\line "
                default:
                    if u.value < 128 { o.unicodeScalars.append(u) }
                    else { for cu in String(u).utf16 { o += "\\u\(Int16(bitPattern: cu))?" } }
                }
            }
            return o
        }
        func tw(_ x: CGFloat) -> Int { Int((x * 20).rounded()) }
        var body = ""
        let ns = doc.string as NSString
        var loc = 0
        while loc < ns.length {
            let pr = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var content = pr
            if content.length > 0, ns.character(at: NSMaxRange(content) - 1) == 10 { content.length -= 1 }
            let ps = (doc.attribute(.paragraphStyle, at: pr.location, effectiveRange: nil) as? NSParagraphStyle) ?? .default
            var p = "\\pard\\plain\\sb0\\sa0"
            let heading = content.length > 0 ? doc.attribute(headingLevel, at: content.location, effectiveRange: nil) as? Int : nil
            if let h = heading { p += "\\s\(h)\\outlinelevel\(h - 1)" }
            switch ps.alignment {
            case .justified: p += "\\qj"
            case .center: p += "\\qc"
            case .right: p += "\\qr"
            default: p += "\\ql"
            }
            if ps.headIndent > 0 || ps.firstLineHeadIndent > 0 {
                p += "\\li\(tw(ps.headIndent))\\fi\(tw(ps.firstLineHeadIndent - ps.headIndent))"
                if ps.headIndent > ps.firstLineHeadIndent { p += "\\tx\(tw(ps.headIndent))" }
            }
            if ps.lineHeightMultiple > 1.01 { p += "\\sl\(Int((240 * ps.lineHeightMultiple).rounded()))\\slmult1" }
            if let block = ps.textBlocks.first {
                let c = colorIndex(block.borderColor(for: .minY) ?? .gray)
                for side in ["t", "l", "b", "r"] { p += "\\brdr\(side)\\brdrs\\brdrw10\\brsp100\\brdrcf\(c)" }
            }
            body += p
            if content.length == 0, pr.location < doc.length, let f = doc.attribute(.font, at: pr.location, effectiveRange: nil) as? NSFont {
                body += "\\fs\(Int((f.pointSize * 2).rounded()))"
            }
            body += " "
            // liste : puce ou numéro que Word reconnaît (et qu'il continue tout seul) ; le texte « •⇥ » / « 1.⇥ » devient la marque
            var runs = content
            let text = ns.substring(with: content)
            if heading == nil, let m = text.range(of: #"^([•–▸○]|\d+[.)])\t"#, options: .regularExpression) {
                let mark = String(text[m].dropLast())
                let markLen = (String(text[m]) as NSString).length
                let f = (doc.attribute(.font, at: content.location, effectiveRange: nil) as? NSFont) ?? NSFont.systemFont(ofSize: 12)
                let fi = fontIndex(f.familyName ?? "Helvetica")
                let indent = tw(ps.headIndent > 0 ? ps.headIndent : 18)
                if mark.first?.isNumber == true {
                    let n = Int(mark.prefix { $0.isNumber }) ?? 1
                    let sep = String(mark.last ?? ".")
                    body += "{\\pntext\\f\(fi) \(esc(mark))\\tab}{\\*\\pn\\pnlvlbody\\pndec\\pnstart\(n)\\pnindent\(indent)\\pnhang{\\pntxta \(esc(sep))}}"
                } else {
                    body += "{\\pntext\\f\(fi) \(esc(mark))\\tab}{\\*\\pn\\pnlvlblt\\pnf\(fi)\\pnindent\(indent)\\pnhang{\\pntxtb \(esc(mark))}}"
                }
                runs = NSRange(location: content.location + markLen, length: content.length - markLen)
            }
            doc.enumerateAttributes(in: runs) { a, r, _ in
                let f = (a[.font] as? NSFont) ?? NSFont.systemFont(ofSize: 12)
                let traits = f.fontDescriptor.symbolicTraits
                var run = "{\\f\(fontIndex(f.familyName ?? "Helvetica"))\\fs\(Int((f.pointSize * 2).rounded()))"
                if traits.contains(.bold) || ((a[.strokeWidth] as? Double) ?? 0) < 0 { run += "\\b" }
                if traits.contains(.italic) || ((a[.obliqueness] as? Double) ?? 0) > 0 { run += "\\i" }
                if let u = a[.underlineStyle] as? Int, u != 0 { run += "\\ul" }
                if let c = a[.foregroundColor] as? NSColor { run += "\\cf\(colorIndex(c))" }
                if let bg = a[.backgroundColor] as? NSColor {
                    let i = colorIndex(bg)
                    run += "\\chshdng0\\chcfpat\(i)\\chcbpat\(i)\\cb\(i)"
                }
                body += run + " " + esc(ns.substring(with: r)) + "}"
            }
            body += "\\par\n"
            loc = max(NSMaxRange(pr), loc + 1)
        }
        let fontTable = fonts.enumerated().map { "{\\f\($0.offset)\\fnil \(esc($0.element));}" }.joined()
        // styles de titre : Word les reconnaît comme ses « Titre 1… » (volet de navigation, table des matières)
        let styles = "{\\stylesheet{\\s0 Normal;}" + (1...6).map { "{\\s\($0)\\outlinelevel\($0 - 1)\\sbasedon0\\snext0 heading \($0);}" }.joined() + "}"
        return "{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl\(fontTable)}{\\colortbl;\(colors.joined())}\(styles)\n" + body + "}"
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
