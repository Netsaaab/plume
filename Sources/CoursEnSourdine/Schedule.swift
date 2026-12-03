import EventKit
import Foundation
import UserNotifications

/// Un créneau de l'emploi du temps.
struct CourseEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var location = ""
    var calendar = ""

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// Type de séance d'après l'intitulé.
    var kind: String? { Kinds.detect(title) }

    /// Intitulé sans « CM », « TD », codes, groupes, salles ni enseignants : un nom de matière possible.
    /// « L3 DROIT - Droit civil - TD gr. 2 » → « Droit civil » ; « CM Droit des sociétés - Amphi B » → « Droit des sociétés »
    var subjectGuess: String { Self.subjectName(from: title) }

    static func subjectName(from title: String) -> String {
        func clean(_ raw: String) -> String {
            var t = raw
            let patterns = [
                #"(?i)\b(CM|TD|TP|TDs|CMs|cours magistral|cours|travaux dirig[ée]s|travaux pratiques|amphi\w*|conf[ée]rence de m[ée]thode|s[ée]minaire)\b"#,
                #"(?i)\b(groupes?|grp|gpe)\.?\s*\w+\b"#, #"(?i)\bgr\.?\s*\d+\w*\b"#, #"(?i)\bs[ée]ance\s*\d+\b"#,
                #"\b(L|M)\s?\d\b"#, #"(?i)\b(UE|EC|ECUE|UEF|UEC)\s*[\w.]*\d[\w.]*\b"#, #"\bS\d\b"#,
                #"\b[A-Z]{2,}[0-9]{2,}[A-Z0-9]*\b"#, #"\b[A-Z0-9]{3,}-[A-Z0-9]{2,}\b"#,
                #"\b(M|Mme|Mr|Pr|Prof|Dr)\.?\s+\p{Lu}[\p{L}-]+"#,
                #"\(.*?\)"#, #"\[.*?\]"#, #"(?i)\b(salle|bât(iment)?|amphith[ée][aâ]tre|en ligne|distanciel|visio)\b.*$"#,
            ]
            for pattern in patterns {
                t = t.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
            }
            t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—:|/·,.;")))
            t = t.replacingOccurrences(of: #"(?i)^(?:(?:de la|de|du|des)\s+|de l'|d')"#, with: "", options: .regularExpression)
            // TOUT EN MAJUSCULES → « Tout en majuscules »
            let letters = t.filter(\.isLetter)
            if letters.count >= 4, Double(letters.filter(\.isUppercase).count) / Double(letters.count) > 0.7 {
                t = t.lowercased()
            }
            return Words.capitalizedFirst(t)
        }
        let parts = title.replacingOccurrences(of: #"\s+[-–—|/]\s+|:|\s-|-\s"#, with: "\u{1}", options: .regularExpression)
            .components(separatedBy: "\u{1}")
            .map { clean($0) }
            .filter { $0.filter(\.isLetter).count >= 3 }
        // la partie la plus parlante (la plus longue) : évite « Droit » dans « L3 DROIT - Droit civil »
        if let best = parts.max(by: { $0.filter(\.isLetter).count < $1.filter(\.isLetter).count }) { return best }
        let whole = clean(title)
        return whole.isEmpty ? title : whole
    }

    func overlap(_ a: Date, _ b: Date) -> TimeInterval {
        max(0, min(end, b).timeIntervalSince(max(start, a)))
    }
}

/// Un calendrier relié par son adresse iCal (Google Agenda, Outlook, iCloud public, ENT, Moodle…).
struct ICSFeed: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case google, outlook, icloud, other
        var id: String { rawValue }
        var label: String {
            switch self {
            case .google: return "Google Agenda"
            case .outlook: return "Outlook · Microsoft 365"
            case .icloud: return "Calendrier Apple (iCloud)"
            case .other: return "Lien iCal (ENT, Moodle…)"
            }
        }
    }
    var id = UUID()
    var kind: Kind
    var name: String
    var url: String
    var lastSync: Date?
    var error: String?
    var eventCount = 0
}

/// Emploi du temps : calendriers du Mac (EventKit) + adresses iCal, lus sur le Mac.
@MainActor
final class ScheduleStore: ObservableObject {
    @Published private(set) var feeds: [ICSFeed] = []
    @Published var useMac: Bool {
        didSet {
            UserDefaults.standard.set(useMac, forKey: Pref.macCalendars)
            if useMac { Task { await requestMacAccess() } }
            revision += 1
        }
    }
    @Published private(set) var macAccess = false
    @Published private(set) var macDenied = false
    @Published private(set) var syncing = false
    @Published private(set) var revision = 0

    private let store = EKEventStore()
    private var parsed: [UUID: [ICSEvent]] = [:]
    private let cacheDir: URL

    init() {
        useMac = UserDefaults.standard.bool(forKey: Pref.macCalendars)
        cacheDir = LibraryStore.localRootURL.appendingPathComponent("calendriers", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if let d = UserDefaults.standard.data(forKey: "icsFeeds"), let list = try? JSONDecoder().decode([ICSFeed].self, from: d) {
            feeds = list
        }
        for f in feeds {
            if let text = try? String(contentsOf: cacheURL(f.id), encoding: .utf8) { parsed[f.id] = ICSParser.parse(text) }
        }
        refreshMacStatus()
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revision += 1 }
        }
    }

    var isConfigured: Bool { (useMac && macAccess) || !feeds.isEmpty }

    var statusText: String {
        var parts: [String] = []
        if useMac && macAccess { parts.append("Calendriers du Mac") }
        for f in feeds {
            if let e = f.error { parts.append("\(f.name) : \(e)") }
            else if let s = f.lastSync { parts.append("\(f.name) · synchronisé \(Self.ago(s))") }
            else { parts.append(f.name) }
        }
        return parts.joined(separator: " · ")
    }

    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "à l'instant" }
        if s < 3600 { return "il y a \(Int(s / 60)) min" }
        if s < 86400 { return "il y a \(Int(s / 3600)) h" }
        return "le \(Fmt.dayShort.string(from: d))"
    }

    // MARK: Calendriers du Mac

    private func refreshMacStatus() {
        let st = EKEventStore.authorizationStatus(for: .event)
        macAccess = st == .fullAccess
        macDenied = st == .denied || st == .restricted
    }

    func requestMacAccess() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            _ = try? await store.requestFullAccessToEvents()
        }
        refreshMacStatus()
        revision += 1
    }

    // MARK: Adresses iCal

    private func cacheURL(_ id: UUID) -> URL { cacheDir.appendingPathComponent(id.uuidString + ".ics") }

    private func persist() {
        if let d = try? JSONEncoder().encode(feeds) { UserDefaults.standard.set(d, forKey: "icsFeeds") }
        revision += 1
    }

    static func normalizedURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("webcal://") { s = "https://" + s.dropFirst(9) }
        guard let u = URL(string: s), u.scheme == "https" || u.scheme == "http" else { return nil }
        return u
    }

    /// Relie un calendrier : télécharge, vérifie qu'il s'agit bien d'un iCal, garde une copie sur le Mac.
    func add(kind: ICSFeed.Kind, url raw: String) async throws -> ICSFeed {
        guard let url = Self.normalizedURL(raw) else { throw ScheduleError.badURL }
        let text = try await download(url)
        let events = ICSParser.parse(text)
        var f = ICSFeed(kind: kind, name: kind == .other ? (url.host ?? "Calendrier") : kind.label, url: url.absoluteString)
        f.lastSync = Date()
        f.eventCount = events.count
        try? text.write(to: cacheURL(f.id), atomically: true, encoding: .utf8)
        parsed[f.id] = events
        feeds.append(f)
        persist()
        return f
    }

    func remove(_ f: ICSFeed) {
        feeds.removeAll { $0.id == f.id }
        parsed[f.id] = nil
        try? FileManager.default.removeItem(at: cacheURL(f.id))
        persist()
    }

    /// Mode démonstration (tests de fabrication) : un emploi du temps d'exemple, sans réseau.
    func loadDemo(_ text: String) {
        let events = ICSParser.parse(text)
        var f = ICSFeed(kind: .other, name: "ENT", url: "https://exemple.invalid/edt.ics")
        f.lastSync = Date()
        f.eventCount = events.count
        parsed[f.id] = events
        feeds = [f]
        revision += 1
    }

    func sync() async {
        guard !syncing else { return }
        syncing = true
        defer { syncing = false }
        refreshMacStatus()
        for i in feeds.indices {
            let f = feeds[i]
            guard let url = URL(string: f.url), !(url.host ?? "").hasSuffix(".invalid") else { continue }
            do {
                let text = try await download(url)
                let events = ICSParser.parse(text)
                parsed[f.id] = events
                try? text.write(to: cacheURL(f.id), atomically: true, encoding: .utf8)
                feeds[i].lastSync = Date()
                feeds[i].eventCount = events.count
                feeds[i].error = nil
            } catch {
                feeds[i].error = "pas de connexion"
            }
        }
        persist()
    }

    private func download(_ url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw ScheduleError.http(h.statusCode) }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
              text.contains("BEGIN:VCALENDAR") else { throw ScheduleError.notICS }
        return text
    }

    enum ScheduleError: LocalizedError {
        case badURL, notICS, http(Int)
        var errorDescription: String? {
            switch self {
            case .badURL: return "Cette adresse n'est pas valide. Elle doit commencer par https:// ou webcal://"
            case .notICS: return "Cette adresse ne renvoie pas un calendrier iCal (.ics)."
            case .http(let c): return c == 404 || c == 403 || c == 401
                ? "Calendrier introuvable ou privé (\(c)). Vérifie que tu as copié l'adresse secrète (privée) au format iCal."
                : "Le serveur du calendrier a répondu \(c)."
            }
        }
    }

    // MARK: Lecture

    /// Créneaux (hors journées entières) entre deux dates, triés.
    func events(from a: Date, to b: Date) -> [CourseEvent] {
        var out: [CourseEvent] = []
        if useMac && macAccess {
            let pred = store.predicateForEvents(withStart: a, end: b, calendars: nil)
            for e in store.events(matching: pred) where !e.isAllDay {
                guard let s = e.startDate, let en = e.endDate else { continue }
                let base = e.eventIdentifier ?? e.calendarItemIdentifier
                out.append(CourseEvent(id: "mac|\(base)|\(Int(s.timeIntervalSince1970))", title: e.title ?? "Cours",
                                       start: s, end: en, location: e.location ?? "", calendar: e.calendar?.title ?? ""))
            }
        }
        for f in feeds {
            for ev in parsed[f.id] ?? [] {
                for occ in ev.occurrences(from: a, to: b) {
                    out.append(CourseEvent(id: "ics|\(ev.uid)|\(Int(occ.start.timeIntervalSince1970))", title: ev.summary,
                                           start: occ.start, end: occ.end, location: ev.location, calendar: f.name))
                }
            }
        }
        return Self.unique(out).sorted { $0.start < $1.start }
    }

    /// Un même cours peut arriver deux fois (même calendrier relié par le Mac et par un lien,
    /// événement répété dans le fichier de l'ENT…) : on n'en garde qu'un.
    static func unique(_ list: [CourseEvent]) -> [CourseEvent] {
        var seenID = Set<String>(), seenSlot = Set<String>(), out: [CourseEvent] = []
        for e in list {
            let slot = "\(Words.norm(e.title))|\(Int(e.start.timeIntervalSince1970))|\(Int(e.end.timeIntervalSince1970))"
            guard !seenID.contains(e.id), !seenSlot.contains(slot) else { continue }
            seenID.insert(e.id); seenSlot.insert(slot); out.append(e)
        }
        return out
    }

    /// Créneau qui recouvre le mieux un enregistrement.
    func event(covering start: Date, duration: TimeInterval) -> CourseEvent? {
        let end = start.addingTimeInterval(max(duration, 60))
        let list = events(from: start.addingTimeInterval(-6 * 3600), to: end.addingTimeInterval(6 * 3600))
        let best = list.max { $0.overlap(start, end) < $1.overlap(start, end) }
        guard let b = best else { return nil }
        let ov = b.overlap(start, end)
        return ov >= min(15 * 60, 0.5 * min(b.duration, end.timeIntervalSince(start))) ? b : nil
    }

    func event(id: String, around date: Date) -> CourseEvent? {
        events(from: date.addingTimeInterval(-86400), to: date.addingTimeInterval(86400)).first { $0.id == id }
    }

    func nextEvent(within days: Int = 7) -> CourseEvent? {
        let now = Date()
        return events(from: now, to: now.addingTimeInterval(Double(days) * 86400)).first { $0.start > now }
    }
}

// MARK: - Rappels

enum Reminders {
    private static let key = "reminders"

    static func isScheduled(_ e: CourseEvent) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(e.id)
    }

    static func toggle(_ e: CourseEvent) async -> Bool {
        let center = UNUserNotificationCenter.current()
        var ids = UserDefaults.standard.stringArray(forKey: key) ?? []
        if ids.contains(e.id) {
            center.removePendingNotificationRequests(withIdentifiers: [e.id])
            ids.removeAll { $0 == e.id }
            UserDefaults.standard.set(ids, forKey: key)
            return false
        }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Cours dans 5 minutes"
        content.body = "\(e.title) commence à \(Fmt.hourText(e.start)). Ouvre Plume pour le transcrire."
        content.sound = .default
        let fire = max(Date().addingTimeInterval(5), e.start.addingTimeInterval(-300))
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
        let req = UNNotificationRequest(identifier: e.id, content: content,
                                        trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        try? await center.add(req)
        ids.append(e.id)
        UserDefaults.standard.set(Array(ids.suffix(200)), forKey: key)
        return true
    }
}

// MARK: - Lecture des fichiers iCal (.ics)

struct ICSEvent {
    var uid = ""
    var summary = ""
    var location = ""
    var start = Date.distantPast
    var end = Date.distantPast
    var durationSecs: TimeInterval?
    var allDay = false
    var timeZone = TimeZone.current
    var rrule: [String: String] = [:]
    var exdates: Set<Int> = []
    var recurrenceID: Date?
    /// Occurrences remplacées par une version modifiée (RECURRENCE-ID)
    var overridden: Set<Int> = []
    var cancelled = false

    struct Occurrence {
        var start: Date
        var end: Date
    }

    func occurrences(from a: Date, to b: Date) -> [Occurrence] {
        guard !allDay, !cancelled else { return [] }
        let dur = end.timeIntervalSince(start)
        guard let freq = rrule["FREQ"] else {
            return start < b && end > a ? [Occurrence(start: start, end: end)] : []
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = 2
        let interval = max(1, Int(rrule["INTERVAL"] ?? "1") ?? 1)
        let count = rrule["COUNT"].flatMap { Int($0) }
        let until = rrule["UNTIL"].flatMap { ICSParser.date($0, tz: TimeZone(identifier: "UTC")!)?.0 }
        let byDay: Set<Int> = Set((rrule["BYDAY"] ?? "").split(separator: ",").compactMap { d in
            let code = String(d.suffix(2))
            return ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7][code]
        })
        if let u = until, u < a { return [] }
        let sw = cal.component(.weekday, from: start)
        let offset = (sw - cal.firstWeekday + 7) % 7
        var out: [Occurrence] = []
        var n = 0
        for i in 0..<(3 * 366) {
            let approx = start.addingTimeInterval(Double(i) * 86400)
            if approx > b.addingTimeInterval(7200) { break }
            if let u = until, approx > u.addingTimeInterval(7200) { break }
            let wd = (sw - 1 + i) % 7 + 1
            var match = false
            switch freq {
            case "DAILY":
                match = i % interval == 0
            case "WEEKLY":
                match = ((i + offset) / 7) % interval == 0 && (byDay.isEmpty ? wd == sw : byDay.contains(wd))
            case "MONTHLY", "YEARLY":
                guard let day = cal.date(byAdding: .day, value: i, to: start) else { break }
                let sameDay = cal.component(.day, from: day) == cal.component(.day, from: start)
                if freq == "MONTHLY" {
                    let months = cal.dateComponents([.month], from: cal.startOfDay(for: start), to: cal.startOfDay(for: day)).month ?? 0
                    match = sameDay && months % interval == 0
                } else {
                    match = sameDay && cal.component(.month, from: day) == cal.component(.month, from: start)
                }
            default:
                match = i == 0
            }
            guard match, let day = cal.date(byAdding: .day, value: i, to: start) else { continue }
            if let u = until, day > u { break }
            n += 1
            if let c = count, n > c { break }
            let key = Int(day.timeIntervalSince1970)
            if exdates.contains(key) || overridden.contains(key) { continue }
            let e = day.addingTimeInterval(dur)
            if day < b && e > a { out.append(Occurrence(start: day, end: e)) }
        }
        return out
    }
}

enum ICSParser {
    static func parse(_ text: String) -> [ICSEvent] {
        // lignes repliées : une ligne qui commence par un espace continue la précédente
        var lines: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            if let f = raw.first, f == " " || f == "\t", !lines.isEmpty {
                lines[lines.count - 1] += raw.dropFirst()
            } else {
                lines.append(String(raw))
            }
        }
        var events: [ICSEvent] = []
        var cur: ICSEvent?
        var depth = 0 // VALARM etc. à l'intérieur d'un VEVENT
        for line in lines {
            if line == "BEGIN:VEVENT" { cur = ICSEvent(); depth = 0; continue }
            if line == "END:VEVENT" {
                if var e = cur, e.start != .distantPast {
                    if let d = e.durationSecs { e.end = e.start.addingTimeInterval(d) }
                    if e.end <= e.start { e.end = e.start.addingTimeInterval(e.allDay ? 86400 : 3600) }
                    events.append(e)
                }
                cur = nil
                continue
            }
            guard cur != nil else { continue }
            if line.hasPrefix("BEGIN:") { depth += 1; continue }
            if line.hasPrefix("END:") { depth -= 1; continue }
            guard depth == 0, let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon]
            let value = String(line[line.index(after: colon)...])
            let parts = head.split(separator: ";")
            let name = parts.first.map { $0.uppercased() } ?? ""
            var params: [String: String] = [:]
            for p in parts.dropFirst() {
                let kv = p.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { params[kv[0].uppercased()] = kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
            }
            let tz = params["TZID"].flatMap { TimeZone(identifier: $0) } ?? TimeZone.current
            switch name {
            case "UID": cur?.uid = value
            case "SUMMARY": cur?.summary = unescape(value)
            case "LOCATION": cur?.location = unescape(value)
            case "STATUS": if value.uppercased() == "CANCELLED" { cur?.cancelled = true }
            case "DTSTART":
                if let r = date(value, tz: tz) {
                    cur?.start = r.0
                    cur?.allDay = r.1 || params["VALUE"] == "DATE"
                    cur?.timeZone = value.hasSuffix("Z") ? TimeZone.current : tz
                }
            case "DTEND":
                if let r = date(value, tz: tz) { cur?.end = r.0 }
            case "DURATION":
                cur?.durationSecs = duration(value)
            case "RRULE":
                var r: [String: String] = [:]
                for kv in value.split(separator: ";") {
                    let x = kv.split(separator: "=", maxSplits: 1)
                    if x.count == 2 { r[x[0].uppercased()] = String(x[1]) }
                }
                cur?.rrule = r
            case "EXDATE":
                for v in value.split(separator: ",") {
                    if let r = date(String(v), tz: tz) { cur?.exdates.insert(Int(r.0.timeIntervalSince1970)) }
                }
            case "RECURRENCE-ID":
                if let r = date(value, tz: tz) { cur?.recurrenceID = r.0 }
            default: break
            }
        }
        // les occurrences modifiées remplacent l'occurrence d'origine
        var overrides: [String: Set<Int>] = [:]
        for e in events { if let r = e.recurrenceID { overrides[e.uid, default: []].insert(Int(r.timeIntervalSince1970)) } }
        for i in events.indices where events[i].recurrenceID == nil && !events[i].rrule.isEmpty {
            events[i].overridden = overrides[events[i].uid] ?? []
        }
        return events.filter { !$0.summary.isEmpty || !$0.uid.isEmpty }
    }

    static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\n", with: " ").replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// 20261202T090000Z, 20261202T090000 (fuseau donné), 20261202 (journée entière)
    static func date(_ raw: String, tz: TimeZone) -> (Date, Bool)? {
        let v = raw.trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if v.count == 8 {
            f.timeZone = tz
            f.dateFormat = "yyyyMMdd"
            return f.date(from: v).map { ($0, true) }
        }
        if v.hasSuffix("Z") {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        } else {
            f.timeZone = tz
            f.dateFormat = "yyyyMMdd'T'HHmmss"
        }
        return f.date(from: v).map { ($0, false) }
    }

    /// PT1H30M, P1D…
    static func duration(_ v: String) -> TimeInterval? {
        var total: Double = 0
        var num = ""
        var inTime = false
        for ch in v.uppercased() {
            switch ch {
            case "P", "+": continue
            case "-": return nil
            case "T": inTime = true
            case "W": total += (Double(num) ?? 0) * 7 * 86400; num = ""
            case "D": total += (Double(num) ?? 0) * 86400; num = ""
            case "H": total += (Double(num) ?? 0) * 3600; num = ""
            case "M": total += (Double(num) ?? 0) * (inTime ? 60 : 30 * 86400); num = ""
            case "S": total += Double(num) ?? 0; num = ""
            default: num.append(ch)
            }
        }
        return total > 0 ? total : nil
    }
}


// MARK: - Matières tirées de l'emploi du temps

struct DetectedSubject: Identifiable, Hashable {
    var key: String
    var name: String
    var count: Int
    var hours: Double
    var kinds: [String]
    var semester: String
    var colorHex: String
    var selected: Bool
    var id: String { key }

    var detail: String {
        var parts = ["\(count) créneau\(count > 1 ? "x" : "")"]
        if !kinds.isEmpty { parts.append(kinds.joined(separator: ", ")) }
        parts.append(Subject.semesterLabel(semester))
        return parts.joined(separator: " · ")
    }
}

enum SubjectDetector {
    /// Clé de regroupement : sans accents, majuscules, ponctuation ni espaces en trop, et au singulier.
    static func key(_ name: String) -> String {
        let n = Words.norm(name).replacingOccurrences(of: "’", with: "'")
        let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { w -> String in
            var s = String(w)
            if s.count > 4, s.hasSuffix("aux") { s = String(s.dropLast(3)) + "al" }
            else if s.count > 3, s.hasSuffix("s") || s.hasSuffix("x") { s.removeLast() }
            return s
        }
        return words.joined(separator: " ")
    }

    /// Regroupe les créneaux par matière (d'après leur intitulé), sans celles qui existent déjà.
    static func detect(_ events: [CourseEvent], existing: [Subject]) -> [DetectedSubject] {
        let ignored = ["reunion", "rdv", "rendez-vous", "anniversaire", "dejeuner", "diner", "pause", "vacances", "ferie",
                       "conge", "medecin", "dentiste", "sport", "soiree", "apero", "rappel", "anniv", "fete"]
        var groups: [String: [CourseEvent]] = [:]
        var names: [String: [String: Int]] = [:]
        for e in events where e.duration >= 30 * 60 && e.duration <= 6 * 3600 {
            let name = e.subjectGuess
            let key = SubjectDetector.key(name)
            guard key.filter(\.isLetter).count >= 3, !ignored.contains(where: { key.contains($0) }) else { continue }
            if Analyzer.matchSubject(e.title, existing) != nil { continue }
            if existing.contains(where: { SubjectDetector.key($0.name) == key }) { continue }
            groups[key, default: []].append(e)
            names[key, default: [:]][name, default: 0] += 1
        }
        let used = Set(existing.map(\.colorHex))
        var palette = Subject.palette.filter { !used.contains($0) }
        if palette.isEmpty { palette = Subject.palette }
        var out: [DetectedSubject] = []
        let cal = Calendar.current
        for (key, list) in groups {
            let kinds = Array(Set(list.compactMap(\.kind))).sorted()
            // un cours revient plusieurs fois ; un événement isolé sans « CM »/« TD » est sans doute personnel
            guard list.count >= 2 || !kinds.isEmpty else { continue }
            // la variante la plus fréquente, en préférant celle qui a ses accents (« sociétés » plutôt que « SOCIETES »)
            func score(_ kv: (key: String, value: Int)) -> Int {
                kv.value + (kv.key != kv.key.folding(options: .diacriticInsensitive, locale: nil) ? 1000 : 0)
            }
            let name = names[key]?.max { score($0) < score($1) }?.key ?? key
            let months = list.map { cal.component(.month, from: $0.start) }
            let firstHalf = months.filter { $0 >= 8 || $0 == 1 }.count
            let semester = firstHalf * 2 >= months.count ? "S1" : "S2"
            let hours = list.reduce(0) { $0 + $1.duration } / 3600
            out.append(DetectedSubject(key: key, name: name, count: list.count, hours: hours, kinds: kinds,
                                       semester: semester, colorHex: "", selected: list.count >= 3 || !kinds.isEmpty))
        }
        out.sort { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
        for i in out.indices { out[i].colorHex = palette[i % palette.count] }
        return out
    }
}
