import AVFoundation
import CommonCrypto
import Foundation

/// Source téléchargeable trouvée dans la page.
enum MediaSource: Equatable {
    case hls(URL)       // flux HLS (.m3u8)
    case file(URL)      // fichier audio/vidéo classique (mp4, m4a, mp3, mov…)

    var url: URL {
        switch self {
        case .hls(let u), .file(let u): return u
        }
    }
    var label: String {
        switch self {
        case .hls: return "flux HLS"
        case .file(let u): return "fichier \(u.pathExtension.lowercased())"
        }
    }
}

enum FetchError: LocalizedError {
    case http(Int, String)
    case unsupported(String)
    var errorDescription: String? {
        switch self {
        case .http(let code, let what): return "Téléchargement refusé (\(code)) : \(what)"
        case .unsupported(let why): return "Ce cours ne peut pas être téléchargé : \(why)"
        }
    }
}

/// Télécharge le son d'un cours avec la connexion (cookies) du navigateur intégré,
/// puis le range en .m4a. Beaucoup plus rapide que de lire la vidéo.
final class Fetcher: @unchecked Sendable {
    let cookies: [HTTPCookie]
    let userAgent: String
    let referer: String?
    private let session: URLSession

    init(cookies: [HTTPCookie], userAgent: String, referer: String?) {
        self.cookies = cookies
        self.userAgent = userAgent
        self.referer = referer
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.timeoutIntervalForRequest = 60
        session = URLSession(configuration: cfg)
    }

    private func headers(for url: URL) -> [String: String] {
        var h = HTTPCookie.requestHeaderFields(with: cookies.filter { c in
            guard let host = url.host?.lowercased() else { return false }
            let d = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let domainOK = host == d || host.hasSuffix("." + d)
            let pathOK = url.path.hasPrefix(c.path) || c.path == "/"
            return domainOK && pathOK && (!c.isSecure || url.scheme == "https")
        })
        h["User-Agent"] = userAgent
        if let r = referer { h["Referer"] = r }
        return h
    }

    func data(_ url: URL, range: (Int, Int)? = nil) async throws -> Data {
        var req = URLRequest(url: url)
        if let r = range { req.setValue("bytes=\(r.1)-\(r.1 + r.0 - 1)", forHTTPHeaderField: "Range") }
        for (k, v) in headers(for: url) { req.setValue(v, forHTTPHeaderField: k) }
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                let (d, resp) = try await session.data(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                    throw FetchError.http(h.statusCode, url.lastPathComponent)
                }
                return d
            } catch {
                lastError = error
                if case FetchError.http(let code, _) = error, code < 500 { throw error }
                try? await Task.sleep(nanoseconds: UInt64(500_000_000 * (attempt + 1)))
            }
        }
        throw lastError ?? FetchError.unsupported("erreur réseau")
    }

    func text(_ url: URL) async throws -> String {
        let d = try await data(url)
        return String(decoding: d, as: UTF8.self)
    }

    /// Télécharge et extrait le son vers `dest` (.m4a). `progress` : 0…1.
    func fetchAudio(_ source: MediaSource, to dest: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        switch source {
        case .file(let url): try await fetchFile(url, to: dest, progress: progress)
        case .hls(let url): try await fetchHLS(url, to: dest, progress: progress)
        }
    }

    // MARK: Fichier classique : téléchargé en plusieurs morceaux en parallèle si le serveur le permet

    private func fetchFile(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cours-file-\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mp4" : url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        progress(0, "Téléchargement du son")
        // Taille et prise en charge des morceaux (Range)
        var probe = URLRequest(url: url)
        for (k, v) in headers(for: url) { probe.setValue(v, forHTTPHeaderField: k) }
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        var total = 0
        if let (_, resp) = try? await session.data(for: probe), let h = resp as? HTTPURLResponse, h.statusCode == 206,
           let cr = h.value(forHTTPHeaderField: "Content-Range"), let slash = cr.lastIndex(of: "/") {
            total = Int(cr[cr.index(after: slash)...]) ?? 0
        }
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        if total > 8_000_000 {
            let parts = 8
            let chunk = (total + parts - 1) / parts
            let handle = try FileHandle(forWritingTo: tmp)
            let lock = NSLock()
            let counter = Counter()
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 0..<parts {
                    let start = i * chunk
                    let length = min(chunk, total - start)
                    guard length > 0 else { continue }
                    group.addTask {
                        // morceaux de 4 Mo pour suivre la progression
                        var o = start
                        while o < start + length {
                            let n = min(4_000_000, start + length - o)
                            let d = try await self.data(url, range: (n, o))
                            lock.lock()
                            defer { lock.unlock() }
                            try handle.seek(toOffset: UInt64(o))
                            try handle.write(contentsOf: d)
                            o += n
                            let done = counter.add(n)
                            progress(Double(done) / Double(total), "Téléchargement du son")
                        }
                    }
                }
                try await group.waitForAll()
            }
            try handle.close()
        } else {
            let d = try await data(url)
            try d.write(to: tmp)
        }
        progress(1, "Extraction du son")
        try await AudioExtractor.extract(from: tmp, to: dest)
    }

    // MARK: HLS

    struct Segment {
        let url: URL
        let key: URL?
        let iv: Data?
        let sequence: Int
        var range: (Int, Int)? = nil // (longueur, début)
    }

    /// « longueur@début » (le début peut manquer : suite du segment précédent)
    private func byteRange(_ s: String, after previousEnd: Int) -> (Int, Int)? {
        let parts = s.split(separator: "@")
        guard let n = Int(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        let o = parts.count > 1 ? Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? previousEnd : previousEnd
        return (n, o)
    }

    private func resolve(_ s: String, _ base: URL) -> URL? { URL(string: s, relativeTo: base)?.absoluteURL }

    private func attributes(_ line: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let colon = line.firstIndex(of: ":") else { return out }
        var rest = Substring(line[line.index(after: colon)...])
        while !rest.isEmpty {
            guard let eq = rest.firstIndex(of: "=") else { break }
            let key = rest[..<eq].trimmingCharacters(in: .whitespaces)
            rest = rest[rest.index(after: eq)...]
            var value = ""
            if rest.first == "\"" {
                rest = rest.dropFirst()
                if let q = rest.firstIndex(of: "\"") {
                    value = String(rest[..<q])
                    rest = rest[rest.index(after: q)...]
                }
            } else {
                let end = rest.firstIndex(of: ",") ?? rest.endIndex
                value = String(rest[..<end])
                rest = rest[end...]
            }
            if rest.first == "," { rest = rest.dropFirst() }
            out[key.uppercased()] = value
        }
        return out
    }

    /// Choisit la liste de lecture à télécharger : piste audio seule si elle existe, sinon la plus légère.
    private func pickMediaPlaylist(_ url: URL) async throws -> (URL, String) {
        let text = try await self.text(url)
        guard text.contains("#EXT-X-STREAM-INF") else { return (url, text) }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var audio: [(URL, Bool)] = []
        var variants: [(URL, Int, String)] = []
        for (i, l) in lines.enumerated() {
            if l.hasPrefix("#EXT-X-MEDIA:") {
                let a = attributes(l)
                if a["TYPE"] == "AUDIO", let uri = a["URI"], let u = resolve(uri, url) { audio.append((u, a["DEFAULT"] == "YES")) }
            } else if l.hasPrefix("#EXT-X-STREAM-INF:") {
                let a = attributes(l)
                var j = i + 1
                while j < lines.count, lines[j].isEmpty || lines[j].hasPrefix("#") { j += 1 }
                if j < lines.count, let u = resolve(lines[j], url) {
                    variants.append((u, Int(a["BANDWIDTH"] ?? "") ?? Int.max, a["CODECS"] ?? ""))
                }
            }
        }
        let chosen: URL
        if let a = audio.first(where: { $0.1 }) ?? audio.first {
            chosen = a.0
        } else {
            let withAudio = variants.filter { $0.2.isEmpty || $0.2.contains("mp4a") || $0.2.contains("ac-3") || $0.2.contains("ec-3") }
            guard let v = (withAudio.isEmpty ? variants : withAudio).min(by: { $0.1 < $1.1 }) else {
                throw FetchError.unsupported("liste de lecture vide")
            }
            chosen = v.0
        }
        return try await pickMediaPlaylist(chosen)
    }

    private func fetchHLS(_ master: URL, to dest: URL, progress: @escaping @Sendable (Double, String) -> Void) async throws {
        progress(0, "Analyse du flux")
        let (playlistURL, text) = try await pickMediaPlaylist(master)
        guard text.contains("#EXT-X-ENDLIST") || text.contains("#EXT-X-PLAYLIST-TYPE:VOD") else {
            throw FetchError.unsupported("c'est un direct, pas un enregistrement")
        }
        var segments: [Segment] = []
        var mapURL: URL?
        var mapRange: (Int, Int)?
        var pendingRange: (Int, Int)?
        var lastEnd = 0
        var key: URL?
        var iv: Data?
        var sequence = 0
        for raw in text.components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                sequence = Int(l.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if l.hasPrefix("#EXT-X-KEY:") {
                let a = attributes(l)
                switch a["METHOD"] {
                case "NONE", nil:
                    key = nil
                    iv = nil
                case "AES-128":
                    key = a["URI"].flatMap { resolve($0, playlistURL) }
                    iv = a["IV"].flatMap { Self.hex($0) }
                default:
                    throw FetchError.unsupported("vidéo protégée (\(a["METHOD"] ?? "?"))")
                }
            } else if l.hasPrefix("#EXT-X-MAP:") {
                let a = attributes(l)
                mapURL = a["URI"].flatMap { resolve($0, playlistURL) }
                mapRange = a["BYTERANGE"].flatMap { byteRange($0, after: 0) }
            } else if l.hasPrefix("#EXT-X-BYTERANGE:") {
                pendingRange = byteRange(String(l.dropFirst("#EXT-X-BYTERANGE:".count)), after: lastEnd)
            } else if !l.hasPrefix("#") {
                if let u = resolve(l, playlistURL) {
                    var seg = Segment(url: u, key: key, iv: iv, sequence: sequence)
                    if let r = pendingRange {
                        seg.range = r
                        lastEnd = r.1 + r.0
                    }
                    segments.append(seg)
                }
                pendingRange = nil
                sequence += 1
            }
        }
        guard !segments.isEmpty else { throw FetchError.unsupported("aucun segment") }

        // Téléchargement en parallèle, dans des fichiers temporaires
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cours-hls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        var fetchedKeys: [URL: Data] = [:]
        for k in Set(segments.compactMap(\.key)) { fetchedKeys[k] = try await data(k) }
        let keys = fetchedKeys
        let list = segments
        let total = segments.count
        let counter = Counter()
        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            func add() {
                let i = next
                next += 1
                let seg = list[i]
                group.addTask {
                    var d = try await self.data(seg.url, range: seg.range)
                    if let k = seg.key, let kd = keys[k] {
                        d = try Self.decrypt(d, key: kd, iv: seg.iv ?? Self.sequenceIV(seg.sequence))
                    }
                    try d.write(to: tmp.appendingPathComponent(String(format: "%06d", i)))
                    let n = counter.increment()
                    progress(Double(n) / Double(total), "Téléchargement du son")
                }
            }
            for _ in 0..<min(8, total) { add() }
            while try await group.next() != nil {
                if next < total { add() }
            }
        }

        // Assemblage
        progress(1, "Extraction du son")
        let first = try Data(contentsOf: tmp.appendingPathComponent("000000"), options: .mappedIfSafe)
        let joined: URL
        if mapURL != nil || Self.looksLikeMP4(first) {
            joined = tmp.appendingPathComponent("joined.mp4")
            FileManager.default.createFile(atPath: joined.path, contents: nil)
            let out = try FileHandle(forWritingTo: joined)
            if let m = mapURL { try out.write(contentsOf: try await data(m, range: mapRange)) }
            for i in 0..<total { try out.write(contentsOf: try Data(contentsOf: tmp.appendingPathComponent(String(format: "%06d", i)), options: .mappedIfSafe)) }
            try out.close()
        } else if first.first == 0x47 {
            // MPEG-TS : on extrait le flux audio (AAC/MP3) des paquets
            var demux = TSDemuxer()
            for i in 0..<total {
                demux.feed(try Data(contentsOf: tmp.appendingPathComponent(String(format: "%06d", i)), options: .mappedIfSafe))
            }
            demux.finish()
            guard let ext = demux.fileExtension else { throw FetchError.unsupported("piste son introuvable ou format audio inconnu") }
            joined = tmp.appendingPathComponent("joined." + ext)
            try demux.output.write(to: joined)
        } else {
            // Segments audio « bruts » (AAC/MP3 avec en-tête ID3)
            joined = tmp.appendingPathComponent("joined.aac")
            var all = Data()
            for i in 0..<total { all.append(Self.stripID3(try Data(contentsOf: tmp.appendingPathComponent(String(format: "%06d", i))))) }
            try all.write(to: joined)
        }
        try await AudioExtractor.extract(from: joined, to: dest)
    }

    final class Counter: @unchecked Sendable {
        private var n = 0
        private let lock = NSLock()
        func increment() -> Int { add(1) }
        func add(_ k: Int) -> Int { lock.lock(); defer { lock.unlock() }; n += k; return n }
    }

    static func looksLikeMP4(_ d: Data) -> Bool {
        guard d.count > 8 else { return false }
        let tag = String(decoding: d[d.startIndex + 4..<d.startIndex + 8], as: UTF8.self)
        return ["ftyp", "styp", "moof", "sidx", "moov"].contains(tag)
    }

    static func stripID3(_ d: Data) -> Data {
        guard d.count > 10, d.starts(with: [0x49, 0x44, 0x33]) else { return d }
        let b = [UInt8](d.prefix(10))
        let size = Int(b[6] & 0x7f) << 21 | Int(b[7] & 0x7f) << 14 | Int(b[8] & 0x7f) << 7 | Int(b[9] & 0x7f)
        return d.count > 10 + size ? d.subdata(in: d.startIndex + 10 + size..<d.endIndex) : d
    }

    static func hex(_ s: String) -> Data? {
        var str = s.lowercased()
        if str.hasPrefix("0x") { str.removeFirst(2) }
        guard str.count % 2 == 0 else { return nil }
        var out = Data()
        var idx = str.startIndex
        while idx < str.endIndex {
            let n = str.index(idx, offsetBy: 2)
            guard let b = UInt8(str[idx..<n], radix: 16) else { return nil }
            out.append(b)
            idx = n
        }
        return out.count == 16 ? out : nil
    }

    static func sequenceIV(_ seq: Int) -> Data {
        var iv = Data(count: 16)
        var v = UInt64(seq).bigEndian
        withUnsafeBytes(of: &v) { iv.replaceSubrange(8..<16, with: $0) }
        return iv
    }

    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { o in
            data.withUnsafeBytes { i in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES128), CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress, i.baseAddress, data.count,
                                o.baseAddress, outCount, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw FetchError.unsupported("déchiffrement impossible") }
        out.count = moved
        return out
    }
}

/// Extrait le flux audio d'un MPEG-TS (segments HLS classiques).
struct TSDemuxer {
    private var pmtPID: Int?
    private var audioPID: Int?
    private var streamType: Int?
    private var pes = Data()
    private(set) var output = Data()

    var fileExtension: String? {
        guard !output.isEmpty, let t = streamType else { return nil }
        switch t {
        case 0x0F: return "aac"
        case 0x03, 0x04: return "mp3"
        case 0x81: return "ac3"
        default: return nil
        }
    }

    mutating func feed(_ data: Data) {
        let bytes = [UInt8](data)
        var i = 0
        while i + 188 <= bytes.count {
            if bytes[i] != 0x47 {
                i += 1
                continue
            }
            packet(bytes, i)
            i += 188
        }
    }

    private mutating func packet(_ b: [UInt8], _ o: Int) {
        let pusi = b[o + 1] & 0x40 != 0
        let pid = Int(b[o + 1] & 0x1f) << 8 | Int(b[o + 2])
        let afc = (b[o + 3] >> 4) & 0x3
        var p = o + 4
        if afc == 2 { return }
        if afc == 3 { p += 1 + Int(b[o + 4]) }
        let end = o + 188
        guard p < end else { return }
        if pid == 0 {
            // PAT
            var q = p + (pusi ? 1 + Int(b[p]) : 0)
            q += 8
            while q + 4 <= end - 4 {
                let program = Int(b[q]) << 8 | Int(b[q + 1])
                let pmt = Int(b[q + 2] & 0x1f) << 8 | Int(b[q + 3])
                if program != 0 { pmtPID = pmt; break }
                q += 4
            }
        } else if pid == pmtPID, audioPID == nil {
            var q = p + (pusi ? 1 + Int(b[p]) : 0)
            guard q + 12 <= end else { return }
            let sectionLength = Int(b[q + 1] & 0x0f) << 8 | Int(b[q + 2])
            let programInfo = Int(b[q + 10] & 0x0f) << 8 | Int(b[q + 11])
            let sectionEnd = min(end - 4, q + 3 + sectionLength - 4)
            q += 12 + programInfo
            while q + 5 <= sectionEnd {
                let type = Int(b[q])
                let epid = Int(b[q + 1] & 0x1f) << 8 | Int(b[q + 2])
                let esInfo = Int(b[q + 3] & 0x0f) << 8 | Int(b[q + 4])
                if [0x0F, 0x03, 0x04, 0x81].contains(type) {
                    audioPID = epid
                    streamType = type
                    break
                }
                q += 5 + esInfo
            }
        } else if pid == audioPID {
            if pusi {
                flush()
                pes = Data(b[p..<end])
            } else {
                pes.append(contentsOf: b[p..<end])
            }
        }
    }

    private mutating func flush() {
        guard pes.count > 9, pes[pes.startIndex] == 0, pes[pes.startIndex + 1] == 0, pes[pes.startIndex + 2] == 1 else { return }
        let headerLength = Int(pes[pes.startIndex + 8])
        let start = pes.startIndex + 9 + headerLength
        if start < pes.endIndex { output.append(pes[start..<pes.endIndex]) }
        pes = Data()
    }

    /// À appeler à la fin : vide le dernier paquet en cours.
    mutating func finish() { flush() }
}
