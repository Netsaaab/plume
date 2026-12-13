import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

// MARK: - Documents importés (PDF, Word, Pages…) : le fichier suivi et la forme du texte

/// Un document importé : le fichier sur le Mac (suivi ou non) et la forme du texte.
struct ImportedDoc: Codable, Hashable {
    var fileName: String
    var ext: String
    var pages = 0
    /// Repère du fichier : il le retrouve même déplacé ou renommé.
    var bookmark: Data?
    var path = ""
    /// Quand le fichier change sur le Mac, le cours se met à jour.
    var follow = true
    /// … et les flashcards et quiz du cours aussi.
    var updateRevisions = true
    /// Date de modification du fichier lors de la dernière lecture.
    var fileDate: Date?
    /// Dernière mise à jour depuis le fichier.
    var updated: Date?
    /// Le fichier suivi est introuvable (supprimé ou déplacé hors d'atteinte).
    var missing = false
    /// Niveau de chaque passage, dans l'ordre des segments : 0 paragraphe, 1 à 3 titres.
    var levels: [Int] = []

    init(fileName: String, ext: String) {
        self.fileName = fileName
        self.ext = ext
    }

    enum CodingKeys: String, CodingKey { case fileName, ext, pages, bookmark, path, follow, updateRevisions, fileDate, updated, missing, levels }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? "document"
        ext = try c.decodeIfPresent(String.self, forKey: .ext) ?? ""
        pages = try c.decodeIfPresent(Int.self, forKey: .pages) ?? 0
        bookmark = try c.decodeIfPresent(Data.self, forKey: .bookmark)
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        follow = try c.decodeIfPresent(Bool.self, forKey: .follow) ?? true
        updateRevisions = try c.decodeIfPresent(Bool.self, forKey: .updateRevisions) ?? true
        fileDate = try c.decodeIfPresent(Date.self, forKey: .fileDate)
        updated = try c.decodeIfPresent(Date.self, forKey: .updated)
        missing = try c.decodeIfPresent(Bool.self, forKey: .missing) ?? false
        levels = try c.decodeIfPresent([Int].self, forKey: .levels) ?? []
    }

    var isPDF: Bool { ext == "pdf" }
    var isSlides: Bool { ext == "pptx" || ext == "key" }

    /// « PDF », « Word », « Pages »…
    var kindLabel: String {
        switch ext {
        case "pdf": return "PDF"
        case "doc", "docx": return "Word"
        case "odt": return "OpenDocument"
        case "rtf", "rtfd": return "RTF"
        case "pages": return "Pages"
        case "key": return "Keynote"
        case "pptx": return "PowerPoint"
        case "md", "markdown": return "Markdown"
        case "html", "htm", "webarchive": return "Page web"
        case "png", "jpg", "jpeg", "heic", "tif", "tiff": return "Image"
        default: return "Texte"
        }
    }

    /// Ce qui s'écrit sur l'icône : « PDF », « DOCX »…
    var badge: String {
        switch ext {
        case "jpeg": return "JPG"
        case "markdown": return "MD"
        case "htm": return "HTML"
        case "text": return "TXT"
        case "tiff": return "TIF"
        default: return String(ext.uppercased().prefix(4))
        }
    }

    var badgeColor: Color {
        switch ext {
        case "pdf": return Color(hex: "#dc2626")
        case "doc", "docx": return Color(hex: "#2563eb")
        case "pptx", "key": return Color(hex: "#ea580c")
        case "pages": return Color(hex: "#f59e0b")
        case "odt": return Color(hex: "#0891b2")
        case "png", "jpg", "jpeg", "heic", "tif", "tiff": return Color(hex: "#7c3aed")
        default: return Color(hex: "#57534e")
        }
    }

    /// « 48 p. », « 12 diapos »
    var shortSize: String {
        guard pages > 0 else { return "" }
        return isSlides ? "\(pages) diapo\(pages > 1 ? "s" : "")" : "\(pages) p."
    }

    /// « PDF · 48 pages · mis à jour le 13 déc. »
    var summary: String {
        var parts = [kindLabel]
        if pages > 0 { parts.append(isSlides ? "\(pages) diapo\(pages > 1 ? "s" : "")" : "\(pages) page\(pages > 1 ? "s" : "")") }
        if let u = updated { parts.append("mis à jour \(Fmt.relativeDay(u) == Fmt.dayShort.string(from: u) ? "le " : "")\(Fmt.relativeDay(u))") }
        return parts.joined(separator: " · ")
    }
}

/// Un bloc de texte lu dans un document : un paragraphe ou un titre.
struct DocBlock: Hashable {
    var level = 0
    var text: String
}

extension Session {
    var isDocument: Bool { document != nil }

    /// Remplace le texte par celui du document (un passage par paragraphe ou titre).
    mutating func setDocumentText(_ blocks: [DocBlock]) {
        segments = blocks.map { Segment(start: 0, end: 0, text: $0.text) }
        document?.levels = blocks.map(\.level)
    }

    /// Le niveau du passage n° i (0 : paragraphe).
    func docLevel(_ i: Int) -> Int {
        guard let l = document?.levels, i < l.count else { return 0 }
        return l[i]
    }

    /// Le texte du document avec ses titres (« # », « ## »), pour l'IA et la copie.
    var documentMarkdown: String {
        segments.enumerated().map { i, s in
            let l = docLevel(i)
            return l > 0 ? String(repeating: "#", count: l) + " " + s.text : s.text
        }.joined(separator: "\n\n")
    }
}

// MARK: - Lecture

enum DocReader {
    struct Result {
        var blocks: [DocBlock]
        var pages: Int
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let extensions: [String] = ["pdf", "docx", "doc", "pages", "odt", "rtf", "rtfd", "txt", "text", "md", "markdown",
                                       "html", "htm", "webarchive", "pptx", "key", "png", "jpg", "jpeg", "heic", "tif", "tiff"]
    static let images: Set<String> = ["png", "jpg", "jpeg", "heic", "tif", "tiff"]

    static func canRead(_ u: URL) -> Bool { extensions.contains(u.pathExtension.lowercased()) }

    static var contentTypes: [UTType] {
        var list = extensions.compactMap { UTType(filenameExtension: $0) }
        for id in ["com.apple.iwork.pages.sffpages", "com.apple.iwork.keynote.sffkey", "com.apple.iwork.pages.pages", "com.apple.iwork.keynote.key"] {
            if let t = UTType(id) { list.append(t) }
        }
        return list
    }

    /// Lit le texte d'un document (hors du fil principal).
    static func read(_ url: URL) async throws -> Result {
        try await Task.detached(priority: .userInitiated) { try readNow(url) }.value
    }

    nonisolated static func readNow(_ url: URL) throws -> Result {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            return try readPDF(url)
        case "pages", "key":
            let pdf = try exportPDF(url, app: ext == "key" ? "Keynote" : "Pages")
            defer { try? FileManager.default.removeItem(at: pdf) }
            return try readPDF(pdf)
        case "pptx":
            return try readPPTX(url)
        case "md", "markdown":
            return Result(blocks: markdown(try text(url)), pages: 0)
        case "txt", "text":
            return Result(blocks: plain(try text(url)), pages: 0)
        default:
            if images.contains(ext) {
                guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw Failure(message: "image illisible")
                }
                let lines = ocr(cg, page: 0)
                if lines.isEmpty { throw Failure(message: "aucun texte trouvé dans l'image") }
                return Result(blocks: structure(lines, joinLines: true), pages: 1)
            }
            return try readRich(url)
        }
    }

    // une ligne (PDF, image) ou un paragraphe (Word…), avec la taille et la graisse de son texte
    struct Line {
        var text: String
        var size: CGFloat
        var bold: Bool
        var page: Int
    }

    private static func text(_ url: URL) throws -> String {
        if let s = try? String(contentsOf: url, encoding: .utf8) { return s }
        if let s = try? String(contentsOf: url, encoding: .isoLatin1) { return s }
        throw Failure(message: "fichier illisible")
    }

    // PDF : le texte de chaque page (ou, pour une page scannée, le texte reconnu par le Mac)
    private static func readPDF(_ url: URL) throws -> Result {
        guard let pdf = PDFDocument(url: url) else { throw Failure(message: "PDF illisible") }
        if pdf.isLocked { throw Failure(message: "PDF protégé par un mot de passe") }
        var lines: [Line] = []
        for p in 0..<pdf.pageCount {
            guard let page = pdf.page(at: p) else { continue }
            let a = page.attributedString
            let raw = a?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if raw.count > 30, let a {
                let ns = a.string as NSString
                var start = 0
                while start < ns.length {
                    let r = ns.lineRange(for: NSRange(location: start, length: 0))
                    let t = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.isEmpty {
                        lines.append(Line(text: "", size: 0, bold: false, page: p))
                    } else {
                        let (size, bold) = fontInfo(a, at: r.location, length: r.length)
                        lines.append(Line(text: t, size: size, bold: bold, page: p))
                    }
                    start = NSMaxRange(r)
                }
            } else {
                // page scannée : le texte reconnu
                let box = page.bounds(for: .mediaBox)
                let scale = max(1, 2200 / max(box.width, box.height))
                let img = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
                if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) { lines += ocr(cg, page: p) }
            }
            lines.append(Line(text: "", size: 0, bold: false, page: p))
        }
        let blocks = structure(lines, joinLines: true)
        if blocks.isEmpty { throw Failure(message: "aucun texte trouvé dans le PDF") }
        return Result(blocks: blocks, pages: pdf.pageCount)
    }

    private static func fontInfo(_ a: NSAttributedString, at loc: Int, length: Int) -> (CGFloat, Bool) {
        var best: (CGFloat, Bool, Int) = (0, false, -1)
        var counts: [String: (CGFloat, Bool, Int)] = [:]
        a.enumerateAttribute(.font, in: NSRange(location: loc, length: max(0, min(length, a.length - loc)))) { v, r, _ in
            guard let f = v as? NSFont else { return }
            let bold = f.fontDescriptor.symbolicTraits.contains(.bold) || f.fontName.lowercased().contains("bold")
                || f.fontName.lowercased().contains("black") || f.fontName.lowercased().contains("heavy")
            let key = "\(Int((f.pointSize * 2).rounded()))-\(bold)"
            let cur = counts[key] ?? (f.pointSize, bold, 0)
            counts[key] = (cur.0, cur.1, cur.2 + r.length)
        }
        for (_, v) in counts where v.2 > best.2 { best = v }
        return (best.0, best.1)
    }

    // Word, OpenDocument, RTF, pages web : le texte mis en forme, paragraphe par paragraphe
    private static func readRich(_ url: URL) throws -> Result {
        var attrs: NSDictionary?
        let a: NSAttributedString
        do {
            a = try NSAttributedString(url: url, options: [:], documentAttributes: &attrs)
        } catch {
            throw Failure(message: "format non reconnu")
        }
        var lines: [Line] = []
        let ns = a.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs]) { sub, r, _, _ in
            let t = (sub ?? "").replacingOccurrences(of: "\u{2028}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return }
            let (size, bold) = fontInfo(a, at: r.location, length: r.length)
            lines.append(Line(text: t, size: size, bold: bold, page: 0))
        }
        let blocks = structure(lines, joinLines: false)
        if blocks.isEmpty { throw Failure(message: "document vide") }
        var pages = 0
        if let n = attrs?[NSAttributedString.DocumentAttributeKey.paperSize] as? NSSize, n.height > 0 {
            // estimation : environ 3 000 signes par page
            pages = max(1, Int((Double(ns.length) / 3000).rounded(.up)))
        }
        return Result(blocks: blocks, pages: pages)
    }

    // texte reconnu dans une image (pages scannées, photos de polycopié)
    private static func ocr(_ img: CGImage, page: Int) -> [Line] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["fr-FR", "en-US"]
        req.usesLanguageCorrection = true
        let h = VNImageRequestHandler(cgImage: img, options: [:])
        try? h.perform([req])
        let obs = (req.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var out: [Line] = []
        var lastBottom: CGFloat?
        for o in obs {
            guard let t = o.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces), !t.isEmpty else { continue }
            let height = o.boundingBox.height * 1000
            // un grand écart vertical : nouveau paragraphe
            if let b = lastBottom, b - o.boundingBox.maxY > o.boundingBox.height * 1.2 {
                out.append(Line(text: "", size: 0, bold: false, page: page))
            }
            out.append(Line(text: t, size: height, bold: false, page: page))
            lastBottom = o.boundingBox.minY
        }
        return out
    }

    // PowerPoint : un titre par diapo, puis ses lignes
    private static func readPPTX(_ url: URL) throws -> Result {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("plume-pptx-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", url.path, dir.path]
        try p.run()
        p.waitUntilExit()
        let slidesDir = dir.appendingPathComponent("ppt/slides", isDirectory: true)
        let files = ((try? fm.contentsOfDirectory(at: slidesDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("slide") && $0.pathExtension == "xml" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { throw Failure(message: "présentation illisible") }
        var blocks: [DocBlock] = []
        for (i, f) in files.enumerated() {
            guard let data = try? Data(contentsOf: f) else { continue }
            let paras = SlideParser.paragraphs(data)
            guard let first = paras.first else { continue }
            blocks.append(DocBlock(level: 2, text: "\(i + 1). \(first)"))
            for t in paras.dropFirst() { blocks.append(DocBlock(level: 0, text: t)) }
        }
        if blocks.isEmpty { throw Failure(message: "aucun texte dans la présentation") }
        return Result(blocks: blocks, pages: files.count)
    }

    private final class SlideParser: NSObject, XMLParserDelegate {
        var paras: [String] = []
        var cur = ""
        var inText = false
        static func paragraphs(_ data: Data) -> [String] {
            let d = SlideParser()
            let p = XMLParser(data: data)
            p.delegate = d
            p.parse()
            return d.paras
        }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName q: String?, attributes: [String: String] = [:]) {
            if name == "a:p" || name == "p" && q == "a:p" { cur = "" }
            if name == "a:t" || q == "a:t" { inText = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inText { cur += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName q: String?) {
            if name == "a:t" || q == "a:t" { inText = false }
            if name == "a:p" || q == "a:p" {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { paras.append(t) }
                cur = ""
            }
        }
    }

    // Pages, Keynote : exportés en PDF par l'application elle-même
    private static func exportPDF(_ url: URL, app: String) throws -> URL {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("plume-\(UUID().uuidString).pdf")
        func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        let script = """
        tell application "\(app)"
            set d to open (POSIX file "\(q(url.path))")
            export d to (POSIX file "\(q(out.path))") as PDF
            close d saving no
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardError = Pipe()
        p.standardOutput = Pipe()
        do { try p.run() } catch { throw Failure(message: "\(app) introuvable") }
        let deadline = Date().addingTimeInterval(120)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        if p.isRunning { p.terminate() }
        guard FileManager.default.fileExists(atPath: out.path) else {
            throw Failure(message: "ouvre-le dans \(app) et exporte-le en PDF (Fichier › Exporter vers › PDF), puis importe le PDF")
        }
        return out
    }

    // MARK: Mise en forme : titres et paragraphes

    /// Numérotation d'un titre : « I. », « A) », « 1. », « 1.2 », « Titre 1 », « Chapitre 2 »…
    private static let numbered = try! NSRegularExpression(pattern:
        #"^(?:(?:[IVXL]{1,6}|[A-H]|\d{1,2}(?:\.\d{1,2}){0,2})\s?[\.\)\-–—:]\s|§\s?\d|(?:Titre|TITRE|Chapitre|CHAPITRE|Partie|PARTIE|Section|SECTION|Sous-section|Leçon|LEÇON|Thème|THÈME)\s+(?:\d+|[IVXL]+|premier|première|1er)\b)"#)

    private static func numbering(_ t: String) -> Int? {
        let r = NSRange(t.startIndex..., in: t)
        guard numbered.firstMatch(in: t, range: r) != nil else { return nil }
        let head = t.prefix(12)
        if head.range(of: #"^(Titre|TITRE|Partie|PARTIE|Chapitre|CHAPITRE|Leçon|LEÇON|Thème|THÈME)"#, options: .regularExpression) != nil { return 1 }
        if head.range(of: #"^[IVXL]{1,6}\s?[\.\)\-–—:]"#, options: .regularExpression) != nil { return 1 }
        if head.range(of: #"^(Section|SECTION|[A-H]\s?[\.\)\-–—:])"#, options: .regularExpression) != nil { return 2 }
        return 3
    }

    private static func endsSentence(_ t: String) -> Bool {
        guard let c = t.last else { return true }
        return ".!?:;»\")…".contains(c)
    }

    private static func startsItem(_ t: String) -> Bool {
        guard let c = t.first else { return false }
        return "•-–—◦▪■●*".contains(c)
    }

    /// Lignes (ou paragraphes) → titres et paragraphes. `joinLines` : les lignes d'un PDF se recollent en paragraphes.
    static func structure(_ raw: [Line], joinLines: Bool) -> [DocBlock] {
        // en-têtes et pieds de page répétés, numéros de page
        var pagesOf: [String: Set<Int>] = [:]
        let pageCount = Set(raw.map(\.page)).count
        for l in raw where !l.text.isEmpty && l.text.count < 90 { pagesOf[Words.norm(l.text), default: []].insert(l.page) }
        let repeated = Set(pagesOf.filter { $0.value.count >= 3 && Double($0.value.count) >= Double(pageCount) * 0.4 }.keys)
        let lines = raw.filter { l in
            if l.text.isEmpty { return true }
            if repeated.contains(Words.norm(l.text)) { return false }
            if l.text.range(of: #"^(?:page\s*)?\d{1,3}(?:\s*/\s*\d{1,3})?$"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
            return true
        }
        // taille du texte courant : celle qui porte le plus de caractères
        var bySize: [Int: Int] = [:]
        for l in lines where !l.text.isEmpty { bySize[Int((l.size * 2).rounded()), default: 0] += l.text.count }
        let body = CGFloat(bySize.max { $0.value < $1.value }?.key ?? 24) / 2
        func bigger(_ l: Line) -> Bool { body > 0 && l.size >= body * 1.12 }
        func isHeading(_ l: Line) -> Bool {
            let t = l.text
            guard t.count <= 140, t.count >= 2, !t.hasSuffix(","), !startsItem(t) else { return false }
            if bigger(l) && t.count <= 120 { return true }
            if numbering(t) != nil && t.count <= 100 && (!t.hasSuffix(".") || t.count < 8) { return true }
            if l.bold && t.count <= 90 && !t.hasSuffix(".") { return true }
            return false
        }
        // niveaux d'après la taille des titres
        let headSizes = Array(Set(lines.filter { !$0.text.isEmpty && isHeading($0) && bigger($0) }.map { Int(($0.size * 2).rounded()) }))
            .sorted(by: >)
        func level(_ l: Line) -> Int {
            if let n = numbering(l.text) { return n }
            if bigger(l), let i = headSizes.firstIndex(of: Int((l.size * 2).rounded())) { return min(3, i + 1) }
            return headSizes.isEmpty ? 2 : min(3, headSizes.count + 1)
        }
        var out: [DocBlock] = []
        var para = ""
        func flush() {
            let t = para.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(DocBlock(level: 0, text: t)) }
            para = ""
        }
        var prevHeading = false
        for l in lines {
            if l.text.isEmpty { if joinLines { flush() }; prevHeading = false; continue }
            if isHeading(l) {
                flush()
                // un titre sur deux lignes (même taille, à la suite)
                if prevHeading, joinLines, let last = out.last, last.level == level(l), !endsSentence(last.text), last.text.count + l.text.count < 140 {
                    out[out.count - 1].text += " " + l.text
                } else {
                    out.append(DocBlock(level: level(l), text: l.text))
                }
                prevHeading = true
                continue
            }
            prevHeading = false
            guard joinLines else {
                out.append(DocBlock(level: 0, text: l.text))
                continue
            }
            if para.isEmpty {
                para = l.text
            } else if startsItem(l.text) {
                flush()
                para = l.text
            } else if para.hasSuffix("-"), let f = l.text.first, f.isLowercase {
                para = String(para.dropLast()) + l.text
            } else if endsSentence(para), para.count > 400 {
                flush()
                para = l.text
            } else {
                para += " " + l.text
            }
        }
        flush()
        return out
    }

    /// Markdown : « # » pour les titres, une ligne vide entre les paragraphes.
    static func markdown(_ s: String) -> [DocBlock] {
        var out: [DocBlock] = []
        var para = ""
        func flush() {
            let t = para.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { out.append(DocBlock(level: 0, text: t)) }
            para = ""
        }
        for raw in s.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let n = line.prefix { $0 == "#" }.count
                out.append(DocBlock(level: min(3, n), text: line.dropFirst(n).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                out.append(DocBlock(level: 0, text: "• " + line.dropFirst(2)))
            } else {
                para += (para.isEmpty ? "" : " ") + line
            }
        }
        flush()
        return out
    }

    /// Texte brut : une ligne vide entre les paragraphes ; les lignes courtes numérotées deviennent des titres.
    static func plain(_ s: String) -> [DocBlock] {
        let lines = s.components(separatedBy: .newlines).map { Line(text: $0.trimmingCharacters(in: .whitespaces), size: 12, bold: false, page: 0) }
        return structure(lines, joinLines: true)
    }
}

// MARK: - Le fichier suivi

@MainActor enum DocFiles {
    /// Copie des PDF, pour la vue « Pages » quand le fichier n'est plus là.
    static var copies: URL { LibraryStore.localRootURL.appendingPathComponent("documents", isDirectory: true) }

    static func copyURL(_ id: UUID) -> URL { copies.appendingPathComponent("\(id.uuidString).pdf") }

    static func keepCopy(_ url: URL, id: UUID) {
        guard url.pathExtension.lowercased() == "pdf" else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: copies, withIntermediateDirectories: true)
        let to = copyURL(id)
        try? fm.removeItem(at: to)
        try? fm.copyItem(at: url, to: to)
    }

    static func removeCopy(_ id: UUID) { try? FileManager.default.removeItem(at: copyURL(id)) }

    static func modDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Le fichier suivi, là où il est maintenant (même déplacé ou renommé), ou nil s'il a disparu.
    static func locate(_ d: ImportedDoc) -> (url: URL, bookmark: Data?)? {
        let fm = FileManager.default
        if let b = d.bookmark {
            var stale = false
            if let u = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
               fm.fileExists(atPath: u.path), !u.path.contains("/.Trash/") {
                return (u, stale ? try? u.bookmarkData() : nil)
            }
        }
        if !d.path.isEmpty, fm.fileExists(atPath: d.path) {
            let u = URL(fileURLWithPath: d.path)
            return (u, try? u.bookmarkData())
        }
        return nil
    }

    /// Le PDF à montrer dans la vue « Pages » : le fichier suivi s'il est là, sinon la copie.
    static func pdfURL(_ s: Session) -> URL? {
        guard let d = s.document, d.isPDF else { return nil }
        if let u = locate(d)?.url { return u }
        let c = copyURL(s.id)
        return FileManager.default.fileExists(atPath: c.path) ? c : nil
    }
}

extension LibraryStore {
    /// Où va un document importé dans une matière : le sous-dossier où sont déjà ses documents, sinon la matière.
    func documentFolder(in folder: UUID) -> UUID {
        guard let f = subject(folder), f.isRoot else { return folder }
        let ids = [f.id] + descendants(of: f.id).map(\.id)
        var best: (UUID, Int)?
        for id in ids {
            let n = sessions.filter { $0.subjectID == id && $0.isDocument }.count
            if n > 0, n > (best?.1 ?? 0) { best = (id, n) }
        }
        if let b = best { return b.0 }
        let named = descendants(of: f.id).first { d in
            ["documents", "polycopies", "polycopie", "poly", "supports", "supports de cours", "cours ecrits"].contains(Words.norm(d.name))
        }
        return named?.id ?? f.id
    }

    /// La matière dont les cours ressemblent le plus au document (mots en commun), pour la proposer.
    func guessSubject(for s: Session) -> Subject? {
        let sample = String((s.title + " " + s.fullText).prefix(6000))
        if let byName = subjectMatching(sample) { return byName }
        func words(_ t: String) -> [String: Int] {
            var c: [String: Int] = [:]
            for w in Words.norm(t).split(whereSeparator: { !$0.isLetter }) where w.count >= 6 { c[String(w), default: 0] += 1 }
            return c
        }
        let mine = words(sample)
        guard !mine.isEmpty else { return nil }
        var best: (Subject, Double)?
        for r in roots {
            let ids = Set([r.id] + descendants(of: r.id).map(\.id))
            let text = sessions.filter { $0.subjectID.map(ids.contains) == true && $0.id != s.id }
                .prefix(12).map { String(($0.rewrites.last?.text ?? $0.fullText).prefix(4000)) }.joined(separator: " ")
            let theirs = words(text)
            guard !theirs.isEmpty else { continue }
            var score = 0.0
            for (w, n) in mine where theirs[w] != nil { score += Double(min(n, 3)) }
            if score > (best?.1 ?? 4) { best = (r, score) }
        }
        return best?.0
    }
}

// MARK: - Importer, suivre, mettre à jour

extension AppState {
    /// « Importer un document… » : dans la matière ou le dossier donné, sinon dans « À ranger ».
    func pickDocuments(into folder: UUID?) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.canChooseFiles = true
        p.allowedContentTypes = DocReader.contentTypes
        p.prompt = "Importer"
        p.message = "PDF, Word, Pages, Keynote, PowerPoint, OpenDocument, RTF, texte, pages web ou images"
        guard p.runModal() == .OK else { return }
        importDocuments(p.urls, into: folder)
    }

    /// Importe tout de suite, sans fenêtre : suivi et mise à jour des révisions activés.
    func importDocuments(_ urls: [URL], into folder: UUID?) {
        let files = urls.filter(DocReader.canRead)
        guard !files.isEmpty else {
            notice = "Ce type de fichier ne peut pas être importé."
            return
        }
        let target = folder.map { library.documentFolder(in: $0) }
        notice = files.count == 1 ? "Lecture de « \(files[0].lastPathComponent) »…" : "Lecture de \(files.count) documents…"
        Task {
            var ids: [UUID] = []
            var failed: [String] = []
            for u in files {
                _ = u.startAccessingSecurityScopedResource()
                do {
                    let r = try await DocReader.read(u)
                    var s = Session(title: u.deletingPathExtension().lastPathComponent, source: .file, sourceName: u.lastPathComponent)
                    s.subjectID = target
                    s.needsFiling = target == nil
                    var d = ImportedDoc(fileName: u.lastPathComponent, ext: u.pathExtension.lowercased())
                    d.bookmark = try? u.bookmarkData()
                    d.path = u.path
                    d.fileDate = DocFiles.modDate(u)
                    d.pages = r.pages
                    s.document = d
                    s.setDocumentText(r.blocks)
                    DocFiles.keepCopy(u, id: s.id)
                    library.save(s)
                    ids.append(s.id)
                } catch {
                    failed.append("« \(u.lastPathComponent) » : \(error.localizedDescription)")
                }
            }
            if ids.isEmpty {
                notice = "Import impossible. " + failed.joined(separator: " · ")
                return
            }
            let place = target.flatMap { library.subject($0)?.name }.map { "« \($0) »" } ?? "« À ranger »"
            var msg = (ids.count == 1 ? "Importé" : "\(ids.count) documents importés") + " dans \(place) · suivi"
            if !failed.isEmpty { msg += " — non importé\(failed.count > 1 ? "s" : "") : " + failed.joined(separator: " · ") }
            let lib = library
            tell(msg, action: ("Ne pas suivre", {
                for id in ids {
                    guard var s = lib.session(id) else { continue }
                    s.document?.follow = false
                    lib.save(s)
                }
            }))
        }
    }

    /// Un message en bas de la fenêtre, avec un bouton (« Ne pas suivre »…).
    func tell(_ message: String, action: (String, @MainActor () -> Void)? = nil) {
        noticeAction = action.map { NoticeAction(message: message, label: $0.0, run: $0.1) }
        notice = message
    }

    /// Range un cours à ranger : titre, dossier, et pour un document, le suivi.
    func file(document id: UUID, title: String, folder: UUID, follow: Bool, updateRevisions: Bool) {
        guard var s = library.session(id) else { return }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { s.title = t }
        s.subjectID = folder
        s.needsFiling = false
        s.suggestion = nil
        if s.document != nil {
            s.document?.follow = follow
            s.document?.updateRevisions = updateRevisions
        }
        library.save(s)
        if finishedID == id { finishedID = nil }
    }

    /// Désigne à nouveau le fichier suivi (« Retrouver… »).
    func relocateDocument(_ id: UUID) {
        guard let s = library.session(id), let d = s.document else { return }
        let p = NSOpenPanel()
        p.allowsMultipleSelection = false
        p.canChooseDirectories = false
        p.allowedContentTypes = DocReader.contentTypes
        p.prompt = "Suivre ce fichier"
        p.message = "Où se trouve maintenant « \(d.fileName) » ?"
        guard p.runModal() == .OK, let u = p.url, var cur = library.session(id) else { return }
        cur.document?.bookmark = try? u.bookmarkData()
        cur.document?.path = u.path
        cur.document?.fileName = u.lastPathComponent
        cur.document?.missing = false
        cur.document?.follow = true
        cur.document?.fileDate = nil
        library.save(cur)
        checkDocuments(only: id)
    }

    func setDocumentFollow(_ id: UUID, follow: Bool? = nil, revisions: Bool? = nil) {
        guard var s = library.session(id), s.document != nil else { return }
        if let follow { s.document?.follow = follow }
        if let revisions { s.document?.updateRevisions = revisions }
        library.save(s)
        if follow == true { checkDocuments(only: id) }
    }

    /// Regarde si les fichiers suivis ont changé ; si oui, le cours (et ses révisions) se met à jour.
    func checkDocuments(only: UUID? = nil) {
        guard !Demo.isOn else { return }
        for s in library.sessions where s.document?.follow == true && (only == nil || s.id == only) {
            guard let d = s.document, !DocWatch.busy.contains(s.id) else { continue }
            guard let loc = DocFiles.locate(d) else {
                if !d.missing, var cur = library.session(s.id) {
                    cur.document?.missing = true
                    library.save(cur)
                }
                continue
            }
            let url = loc.url, fresh = loc.bookmark
            var cur = s
            var changed = false
            if d.missing || fresh != nil || url.path != d.path {
                cur.document?.missing = false
                if let fresh { cur.document?.bookmark = fresh }
                cur.document?.path = url.path
                cur.document?.fileName = url.lastPathComponent
                changed = true
            }
            let date = DocFiles.modDate(url)
            if let date, let known = d.fileDate, date.timeIntervalSince(known) < 1 {
                if changed { library.save(cur) }
                continue
            }
            if changed { library.save(cur) }
            DocWatch.busy.insert(s.id)
            let id = s.id
            Task {
                defer { DocWatch.busy.remove(id) }
                guard let r = try? await DocReader.read(url), !r.blocks.isEmpty, var now = library.session(id) else { return }
                let old = now.segments.map(\.text)
                let new = r.blocks.map(\.text)
                now.document?.fileDate = date
                now.document?.pages = r.pages
                if old.map(Words.norm) == new.map(Words.norm) {
                    library.save(now)
                    return
                }
                now.setDocumentText(r.blocks)
                now.document?.updated = Date()
                library.save(now)
                DocFiles.keepCopy(url, id: id)
                let revise = now.document?.updateRevisions == true && (!now.decks.isEmpty || !now.quizzes.isEmpty)
                tell("« \(now.title) » mis à jour depuis le fichier" + (revise ? " · révisions aussi" : ""))
                if revise { await updateRevisions(id, old: old, new: new) }
            }
        }
    }

    /// Les passages ajoutés ou modifiés donnent de nouvelles cartes et questions ; une carte déjà là est réécrite et repasse « à revoir ».
    private func updateRevisions(_ id: UUID, old: [String], new: [String]) async {
        let known = Set(old.map(Words.norm))
        let changed = new.filter { !known.contains(Words.norm($0)) && $0.count > 25 }
        guard !changed.isEmpty, let s = library.session(id) else { return }
        guard let provider = StudyEngine.provider else {
            tell("« \(s.title) » : pour mettre à jour tes révisions toute seule, Plume a besoin d'une IA configurée (Réglages › IA).")
            return
        }
        var prefs = StudyProfiles.active().prefs
        prefs.cardsAll = true
        prefs.quizAll = true
        let text = changed.joined(separator: "\n\n")
        if !s.decks.isEmpty, let r = try? await StudyAI.generate(quiz: false, prefs: prefs, title: s.title, text: text, provider: provider, progress: { _ in }),
           var cur = library.session(id), !cur.decks.isEmpty {
            var deck = cur.decks[cur.decks.count - 1]
            for var c in r.cards {
                c.source = nil
                let key = Words.norm(c.front)
                if let i = deck.cards.firstIndex(where: { Words.norm($0.front) == key }) {
                    deck.cards[i].back = c.back
                    deck.cards[i].interval = 0
                    deck.cards[i].due = .distantPast
                } else {
                    deck.cards.append(c)
                }
            }
            cur.decks[cur.decks.count - 1] = deck
            library.save(cur)
        }
        if !s.quizzes.isEmpty, let r = try? await StudyAI.generate(quiz: true, prefs: prefs, title: s.title, text: text, provider: provider, progress: { _ in }),
           var cur = library.session(id), !cur.quizzes.isEmpty {
            var quiz = cur.quizzes[cur.quizzes.count - 1]
            let have = Set(quiz.questions.map { Words.norm($0.question) })
            quiz.questions += r.questions.filter { !have.contains(Words.norm($0.question)) }
            cur.quizzes[cur.quizzes.count - 1] = quiz
            library.save(cur)
        }
    }
}

/// Les fichiers en cours de relecture (pour ne pas les lire deux fois).
@MainActor enum DocWatch {
    static var busy = Set<UUID>()
}

/// Le bouton d'un message en bas de la fenêtre.
struct NoticeAction {
    let message: String
    let label: String
    let run: @MainActor () -> Void
}
