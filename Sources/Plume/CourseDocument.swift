import AppKit

/// Copie du cours mis en page avec sa mise en forme (titres, listes, gras), pour le coller dans son propre
/// document (Word, Pages, Google Docs, Notes…), à la suite du cours précédent.
enum RichText {
    static let bodyFont = "Helvetica Neue"

    private static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        var f = NSFont(name: bodyFont, size: size) ?? NSFont.systemFont(ofSize: size)
        var traits: NSFontTraitMask = []
        if bold { traits.insert(.boldFontMask) }
        if italic { traits.insert(.italicFontMask) }
        if !traits.isEmpty { f = NSFontManager.shared.convert(f, toHaveTrait: traits) }
        return f
    }

    private static func paragraph(before: CGFloat, after: CGFloat, indent: CGFloat = 0, head: CGFloat? = nil) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = before
        p.paragraphSpacing = after
        p.lineSpacing = 2
        p.firstLineHeadIndent = head ?? indent
        p.headIndent = indent
        return p
    }

    /// Gras (**…**) et italique (*…* ou _…_) dans une ligne.
    private static func inline(_ text: String, size: CGFloat, bold: Bool = false, color: NSColor = .textColor,
                               style: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var rest = Substring(text)
        var isBold = false, isItalic = false
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            out.append(NSAttributedString(string: buffer, attributes: [
                .font: font(size, bold: bold || isBold, italic: isItalic), .foregroundColor: color, .paragraphStyle: style]))
            buffer = ""
        }
        while let c = rest.first {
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

    /// Markdown (tel que l'écrivent les IA) → texte mis en forme.
    static func attributed(_ markdown: String, demoteFirstTitle: Bool = false, base: CGFloat = 12, forScreen: Bool = false) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var firstTitleSeen = false
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("```") { continue }
            if line == "---" || line == "***" {
                out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: paragraph(before: 4, after: 4)]))
                continue
            }
            var text = line
            var attr: NSAttributedString
            if line.hasPrefix("#") {
                var level = line.prefix { $0 == "#" }.count
                text = String(line.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if demoteFirstTitle && level == 1 && !firstTitleSeen { firstTitleSeen = true; continue }
                if demoteFirstTitle { level += 1 }
                let size: CGFloat = level <= 1 ? base + 10 : level == 2 ? base + 5 : level == 3 ? base + 2.5 : base + 1
                attr = inline(text, size: size, bold: true, style: paragraph(before: level <= 2 ? 14 : 9, after: 5))
            } else if let r = line.range(of: #"^([-*•+])\s+"#, options: .regularExpression) {
                let depth = CGFloat((raw.prefix { $0 == " " }.count) / 2)
                text = "•\t" + line[r.upperBound...]
                attr = inline(text, size: base, style: paragraph(before: 0, after: 3, indent: 18 + depth * 16, head: depth * 16))
            } else if let r = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) {
                text = line[..<r.upperBound].trimmingCharacters(in: .whitespaces) + "\t" + line[r.upperBound...]
                attr = inline(text, size: base, style: paragraph(before: 0, after: 3, indent: 22, head: 0))
            } else if line.hasPrefix(">") {
                text = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                attr = inline("*" + text + "*", size: base, color: .secondaryLabelColor, style: paragraph(before: 3, after: 6, indent: 14))
            } else {
                attr = inline(text, size: base, style: paragraph(before: 0, after: 7))
            }
            out.append(attr)
            out.append(NSAttributedString(string: "\n"))
        }
        // couleurs fixes pour un document (pas celles du thème sombre de l'écran) ; à l'écran, celles du thème
        if !forScreen {
            out.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: out.length))
        }
        return out
    }

    /// Copie le cours mis en forme : il se colle tel quel dans Word, Pages, Google Docs ou Notes.
    static func copy(_ markdown: String) {
        put(attributed(markdown), plain: markdown)
    }

    /// Met un texte mis en forme dans le presse-papiers (RTF, texte noir) et sa version simple.
    static func put(_ a: NSAttributedString, plain: String) {
        let doc = NSMutableAttributedString(attributedString: a)
        // pas de paragraphes vides (ils redonneraient des blancs dans Word)
        var i = doc.length - 1
        let str = doc.string as NSString
        while i > 0 {
            if str.character(at: i) == 10, str.character(at: i - 1) == 10 { doc.deleteCharacters(in: NSRange(location: i, length: 1)) }
            i -= 1
        }
        let all = NSRange(location: 0, length: doc.length)
        doc.addAttribute(.foregroundColor, value: NSColor.black, range: all)
        // espacement avant et après les paragraphes : 0 pt, pour que le texte collé dans Word ou Pages
        // prenne la mise en forme du document sans grands blancs
        doc.enumerateAttribute(.paragraphStyle, in: all) { value, range, _ in
            let ps = ((value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            ps.paragraphSpacing = 0
            ps.paragraphSpacingBefore = 0
            doc.addAttribute(.paragraphStyle, value: ps, range: range)
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        if let rtf = try? doc.data(from: NSRange(location: 0, length: doc.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(plain, forType: .string)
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
