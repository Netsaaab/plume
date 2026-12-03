import AppKit

/// Le cours mis en page, prêt à partir ailleurs : texte mis en forme (titres, listes, gras) pour Word, Pages,
/// Google Docs ou Notes, et un document par dossier qui enchaîne les cours dans l'ordre, chacun à la suite du précédent.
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
    static func attributed(_ markdown: String, demoteFirstTitle: Bool = false, base: CGFloat = 12) -> NSAttributedString {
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
        // couleurs fixes pour un document (pas celles du thème sombre de l'écran)
        out.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// Copie le cours mis en forme : il se colle tel quel dans Word, Pages, Google Docs ou Notes.
    static func copy(_ markdown: String) {
        let a = attributed(markdown)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let rtf = try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(markdown, forType: .string)
    }

    /// Document Word (.docx).
    static func docx(_ a: NSAttributedString) -> Data? {
        try? a.data(from: NSRange(location: 0, length: a.length),
                    documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    }
}

extension LibraryStore {
    /// Nom du document d'un dossier : « Contrats spéciaux — CM.docx ».
    func documentName(for folderID: UUID) -> String {
        Self.clean((path(of: folderID) ?? "Cours").replacingOccurrences(of: " › ", with: " — "), max: 90) + ".docx"
    }

    /// Cours d'un dossier qui ont une mise en page, dans l'ordre où ils ont eu lieu.
    func laidOutCourses(in folderID: UUID) -> [Session] {
        (sessions + archivedSessions)
            .filter { $0.subjectID == folderID && !$0.rewrites.isEmpty }
            .sorted { $0.when < $1.when }
    }

    /// Le document qui enchaîne les cours d'un dossier : chaque cours à la suite du précédent.
    static func buildDocument(title: String, courses: [Session]) -> NSAttributedString {
        let doc = NSMutableAttributedString()
        let head = NSMutableParagraphStyle()
        head.paragraphSpacing = 4
        doc.append(NSAttributedString(string: title + "\n", attributes: [
            .font: NSFont(name: RichText.bodyFont + " Bold", size: 24) ?? NSFont.boldSystemFont(ofSize: 24),
            .foregroundColor: NSColor.black, .paragraphStyle: head]))
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateStyle = .long
        for (i, s) in courses.enumerated() {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = i == 0 ? 16 : 30
            p.paragraphSpacing = 2
            doc.append(NSAttributedString(string: s.title + "\n", attributes: [
                .font: NSFont(name: RichText.bodyFont + " Bold", size: 20) ?? NSFont.boldSystemFont(ofSize: 20),
                .foregroundColor: NSColor.black, .paragraphStyle: p]))
            let meta = NSMutableParagraphStyle()
            meta.paragraphSpacing = 10
            doc.append(NSAttributedString(string: ([s.kind, f.string(from: s.when)].compactMap { $0 }).joined(separator: " · ") + "\n", attributes: [
                .font: NSFont(name: RichText.bodyFont, size: 11) ?? NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.darkGray, .paragraphStyle: meta]))
            if let r = s.rewrites.last {
                doc.append(RichText.attributed(r.text, demoteFirstTitle: true))
            }
        }
        return doc
    }
}
