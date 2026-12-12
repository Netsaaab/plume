import SwiftUI
import UniformTypeIdentifiers

struct CalendarView: View {
    @Environment(\.uiScale) private var scale
    @EnvironmentObject var state: AppState
    @EnvironmentObject var schedule: ScheduleStore
    @EnvironmentObject var library: LibraryStore
    @State private var weekStart = CalendarView.monday(of: Date())
    @State private var importFor: CourseEvent?

    static func monday(of d: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = .current
        return cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if schedule.isConfigured {
                header
                legend
                grid
            } else {
                emptyState
            }
        }
        .uiMaxWidth(1100)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .uiPadding(.horizontal, 24)
        .uiPadding(.top, 6)
        .uiPadding(.bottom, 16)
        .task { await schedule.sync() }
        // un nouveau clic sur « Emploi du temps » revient à la semaine en cours
        .onChange(of: state.reselectTick) { _, _ in
            if state.reselectedTab == .calendar { withAnimation(.easeInOut(duration: 0.2)) { weekStart = CalendarView.monday(of: Date()) } }
        }
        .fileImporter(isPresented: Binding(get: { importFor != nil }, set: { if !$0 { importFor = nil } }),
                      allowedContentTypes: [.audiovisualContent, .audio, .movie]) { result in
            if case .success(let url) = result, let e = importFor {
                state.enqueue([url], event: e)
                state.home()
            }
            importFor = nil
        }
    }

    // MARK: - En-tête

    private var header: some View {
        let end = cal.date(byAdding: .day, value: 4, to: weekStart) ?? weekStart
        return HStack(spacing: 8) {
            Button { weekStart = cal.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart } label: { Image(systemName: "chevron.left") }
                .buttonStyle(OutlineButton(compact: true))
            Text("\(Fmt.dayShort.string(from: weekStart)) – \(Fmt.dayShort.string(from: end))")
                .uiFont(22, weight: .bold)
                .uiPadding(.horizontal, 4)
            Button { weekStart = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart } label: { Image(systemName: "chevron.right") }
                .buttonStyle(OutlineButton(compact: true))
            Button("Aujourd'hui") { weekStart = Self.monday(of: Date()) }.buttonStyle(OutlineButton(compact: true))
            Spacer()
            HStack(spacing: 6) {
                if schedule.syncing { ProgressView().controlSize(.small) } else { Circle().fill(Color.green).uiFrame(width: 7, height: 7) }
                Text(schedule.statusText).lineLimit(1)
            }
            .uiFont(12.5)
            .foregroundStyle(.secondary)
            Button("Calendriers…") { state.settingsSection = .calendar; state.go(.settings) }.buttonStyle(OutlineButton(compact: true))
        }
    }

    private var legend: some View {
        HStack(spacing: 18) {
            Label { Text("Transcrit, cliquer pour ouvrir") } icon: { Image(systemName: "checkmark").foregroundStyle(.green) }
            Label { Text("Pas de transcription") } icon: { Image(systemName: "circle") }
            Label { Text("À venir, rappel possible") } icon: { Image(systemName: "clock") }
        }
        .uiFont(12)
        .foregroundStyle(.secondary)
    }

    // MARK: - Grille de la semaine

    private struct Placed: Identifiable {
        let event: CourseEvent
        let column: Int
        let columns: Int
        var id: String { event.id }
    }

    private var grid: some View {
        let _ = schedule.revision
        let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
        let events = schedule.events(from: weekStart, to: weekEnd)
        let hasWeekend = events.contains { cal.component(.weekday, from: $0.start) == 1 || cal.component(.weekday, from: $0.start) == 7 }
        let dayCount = hasWeekend ? 7 : 5
        let firstHour = min(8, events.map { cal.component(.hour, from: $0.start) }.min() ?? 8)
        let lastHour = max(19, events.map { cal.component(.hour, from: $0.end) + (cal.component(.minute, from: $0.end) > 0 ? 1 : 0) }.max() ?? 19)
        let hourH: CGFloat = 46 * scale
        let days: [Date] = (0..<dayCount).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }

        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                Color.clear.uiFrame(width: 44, height: 1)
                ForEach(days, id: \.self) { d in
                    let today = cal.isDateInToday(d)
                    Text(Fmt.weekdayShort.string(from: d).capitalized)
                        .uiFont(12, weight: .semibold)
                        .foregroundStyle(today ? Color.page : Color.primary)
                        .uiPadding(.horizontal, 6).uiPadding(.vertical, 2)
                        .background(today ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .uiPadding(.leading, 6)
                }
            }
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        ForEach(firstHour..<lastHour, id: \.self) { h in
                            Text("\(h) h").uiFont(11).foregroundStyle(.secondary)
                                .frame(width: 44, height: hourH, alignment: .topTrailing)
                                .uiPadding(.trailing, 8)
                                .offset(y: -6)
                        }
                    }
                    .uiFrame(width: 44)
                    ForEach(days, id: \.self) { d in
                        let dayEvents = events.filter { cal.isDate($0.start, inSameDayAs: d) }
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(firstHour..<lastHour, id: \.self) { _ in
                                    Rectangle().fill(Color.clear).frame(height: hourH)
                                        .overlay(alignment: .top) { Rectangle().fill(Color.line).uiHeight(1) }
                                }
                            }
                            GeometryReader { geo in
                                ForEach(layout(dayEvents)) { p in
                                    let top = CGFloat(minutes(p.event.start) - firstHour * 60) / 60 * hourH
                                    let height = max(26, CGFloat(p.event.duration / 3600) * hourH - 3)
                                    let w = (geo.size.width - 6) / CGFloat(p.columns)
                                    EventBlock(event: p.event, onImport: { importFor = p.event })
                                        .frame(width: w - 3, height: height)
                                        .offset(x: 3 + CGFloat(p.column) * w, y: top + 1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: CGFloat(lastHour - firstHour) * hourH)
                        .overlay(alignment: .leading) { Rectangle().fill(Color.line).uiFrame(width: 1) }
                    }
                }
                .uiPadding(.top, 8)
            }
        }
    }

    private func minutes(_ d: Date) -> Int {
        cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d)
    }

    /// Créneaux qui se chevauchent : côte à côte.
    private func layout(_ events: [CourseEvent]) -> [Placed] {
        var out: [Placed] = []
        var group: [CourseEvent] = []
        var groupEnd = Date.distantPast
        func flush() {
            var colsEnd: [Date] = []
            var assigned: [(CourseEvent, Int)] = []
            for e in group {
                if let i = colsEnd.firstIndex(where: { $0 <= e.start }) {
                    colsEnd[i] = e.end
                    assigned.append((e, i))
                } else {
                    colsEnd.append(e.end)
                    assigned.append((e, colsEnd.count - 1))
                }
            }
            for a in assigned { out.append(Placed(event: a.0, column: a.1, columns: max(1, colsEnd.count))) }
            group = []
        }
        for e in ScheduleStore.unique(events).sorted(by: { $0.start < $1.start }) {
            if e.start >= groupEnd, !group.isEmpty { flush() }
            group.append(e)
            groupEnd = max(groupEnd, e.end)
        }
        if !group.isEmpty { flush() }
        return out
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Emploi du temps").uiFont(26, weight: .bold)
            Card(padding: 20) {
                Text("Relie ton emploi du temps").uiFont(16, weight: .semibold)
                Text("Chaque créneau sera relié à sa transcription, et les cours enregistrés pendant un créneau seront nommés et rangés tout seuls.")
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("Utiliser les calendriers du Mac") { schedule.useMac = true }.buttonStyle(PrimaryButton())
                    Button("Google, Outlook, iCloud ou ENT…") { state.settingsSection = .calendar; state.go(.settings) }.buttonStyle(OutlineButton())
                }
                if schedule.macDenied {
                    Text("L'accès aux calendriers a été refusé. Autorise « Plume » dans Réglages Système › Confidentialité et sécurité › Calendriers.")
                        .uiFont(12.5).foregroundStyle(.orange)
                }
            }
            .uiMaxWidth(620)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Un créneau : couleur de la matière et état de la transcription.
struct EventBlock: View {
    let event: CourseEvent
    var onImport: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @State private var reminded = false
    @State private var picking = false

    private var linked: Session? {
        if let s = library.sessions.first(where: { $0.eventID == event.id }) { return s }
        return library.sessions.first { s in
            guard let r = s.recordedAt else { return false }
            let end = r.addingTimeInterval(max(s.duration, 60))
            let ov = event.overlap(r, end)
            return ov >= min(15 * 60, 0.5 * min(event.duration, end.timeIntervalSince(r)))
        }
    }

    var body: some View {
        let subj = Analyzer.matchSubject(event.title, library.roots)
        let color = subj?.color ?? Color.secondary
        let past = event.end < Date()
        let session = linked
        VStack(alignment: .leading, spacing: 3) {
            Text(event.title).uiFont(12, weight: .semibold).lineLimit(2)
            if event.duration >= 3600, !event.location.isEmpty {
                Text(event.location).uiFont(11).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let s = session {
                Label { Text(s.status == .running ? "En cours…" : "Transcrit · \(Fmt.long(s.duration))") } icon: {
                    Image(systemName: "checkmark").foregroundStyle(.green)
                }
                .uiFont(11)
            } else if event.start <= Date() {
                Button { picking = true } label: { Label("Ajouter un cours", systemImage: "plus") }
                    .buttonStyle(OutlineButton(compact: true))
                    .uiFont(11)
            } else {
                Button {
                    Task { reminded = await Reminders.toggle(event) }
                } label: {
                    Label(reminded ? "Rappel \(Fmt.hourText(event.start.addingTimeInterval(-300)))" : "À venir · me rappeler",
                          systemImage: reminded ? "bell.fill" : "clock")
                }
                .buttonStyle(PressStyle())
                .uiFont(11)
                .foregroundStyle(.secondary)
            }
        }
        .uiPadding(.horizontal, 7)
        .uiPadding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(past || session != nil ? color.opacity(0.13) : Color.page, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: past || session != nil ? [] : [4, 3])).foregroundStyle(color.opacity(0.5)))
        .overlay(alignment: .leading) { UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 8).fill(color).uiFrame(width: 3) }
        .contentShape(Rectangle())
        .onTapGesture { if let s = session { state.go(.course(s.id)) } }
        .contextMenu {
            if let s = session {
                Button("Ouvrir la transcription") { state.go(.course(s.id)) }
            }
            if event.start <= Date() && event.end >= Date() && session == nil {
                Button("Transcrire ce cours au micro") {
                    controller.startMic(options: state.liveOptions(title: event.title))
                }
            }
            if session == nil && event.start <= Date() {
                Button("Ajouter un cours de Plume…") { picking = true }
                Button("Importer un fichier audio ou vidéo…", action: onImport)
            }
            if let s = session, s.eventID == event.id {
                Button("Changer de cours…") { picking = true }
                Button("Détacher le cours de ce créneau") { state.unlink(s.id) }
            }
            if !past {
                Button(reminded ? "Annuler le rappel" : "Me le rappeler 5 min avant") {
                    Task { reminded = await Reminders.toggle(event) }
                }
            }
            Divider()
            if subj == nil {
                Button("Créer la matière « \(event.subjectGuess) »") {
                    var d = DetectedSubject(key: SubjectDetector.key(event.subjectGuess), name: event.subjectGuess, count: 1, hours: event.duration / 3600,
                                            kinds: event.kind.map { [$0] } ?? [], semester: "S1", colorHex: "", selected: true)
                    let used = Set(library.roots.map(\.colorHex))
                    d.colorHex = Subject.palette.first { !used.contains($0) } ?? "#3b82f6"
                    state.createSubjects([d])
                }
            } else if let subj {
                Button("Voir la matière « \(subj.name) »") { state.go(.courses) }
            }
            Button("Copier l'intitulé du créneau") { CourseExport.copyText(event.title) }
        }
        .help("\(event.title)\n\(Fmt.hourText(event.start)) – \(Fmt.hourText(event.end))\(event.location.isEmpty ? "" : "\n" + event.location)")
        .onAppear { reminded = Reminders.isScheduled(event) }
        .popover(isPresented: $picking, arrowEdge: .trailing) {
            LinkCoursePicker(event: event, onImport: onImport) { picking = false }
                .environmentObject(state).environmentObject(library)
        }
    }
}

/// Choisir, parmi les cours déjà dans Plume, celui qui correspond à un créneau.
struct LinkCoursePicker: View {
    let event: CourseEvent
    var onImport: () -> Void
    var onDone: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var query = ""

    private var candidates: [Session] {
        let q = Words.norm(query)
        return library.sessions
            .filter { $0.eventID == nil || $0.eventID == event.id }
            .filter { q.isEmpty || Words.norm($0.title).contains(q) }
            .sorted { abs($0.when.timeIntervalSince(event.start)) < abs($1.when.timeIntervalSince(event.start)) }
            .prefix(40)
            .map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ajouter un cours à ce créneau").uiFont(14, weight: .semibold)
            Text("\(event.title) · \(Fmt.dayShort.string(from: event.start)), \(Fmt.hourText(event.start))")
                .uiFont(12).foregroundStyle(.secondary).lineLimit(2)
            SearchField(prompt: "Chercher un cours", text: $query)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(candidates) { s in
                        Button {
                            state.link(s.id, to: event)
                            state.notice = "« \(s.title) » ajouté au créneau du \(Fmt.dayShort.string(from: event.start))."
                            onDone()
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(Color(hex: library.color(of: s.subjectID) ?? "#9ca3af")).uiFrame(width: 7, height: 7)
                                Text(s.title).uiFont(13).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(Fmt.dayShort.string(from: s.when)).uiFont(11.5).foregroundStyle(.secondary)
                            }
                            .uiPadding(.horizontal, 8).uiPadding(.vertical, 6)
                            .background(Calendar.current.isDate(s.when, inSameDayAs: event.start) ? Color.soft : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                    }
                    if candidates.isEmpty {
                        Text(query.isEmpty ? "Aucun cours dans Plume pour l'instant." : "Aucun cours ne correspond.")
                            .uiFont(12.5).foregroundStyle(.secondary).uiPadding(8)
                    }
                }
            }
            .frame(maxHeight: 260)
            Divider()
            Button { onDone(); onImport() } label: { Label("Importer un fichier audio ou vidéo…", systemImage: "folder") }
                .buttonStyle(PressStyle()).uiFont(12.5).foregroundStyle(.secondary)
        }
        .uiPadding(16)
        .uiFrame(width: 340)
    }
}
