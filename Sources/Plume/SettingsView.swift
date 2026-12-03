import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage(Pref.textSize) private var textSize = 1
    @AppStorage(Pref.uiScale) private var uiScale = "auto"
    @State private var archiving = false
    @AppStorage(Pref.courseDocument) private var courseDocument = true
    @AppStorage(Pref.locale) private var localeID = "fr-FR"
    @AppStorage(Pref.micBoost) private var micBoost = "auto"
    @AppStorage(Pref.browserSpeed) private var browserSpeed = 0.0
    @AppStorage(Pref.naming) private var naming = "propose"
    @AppStorage(Pref.useCalendar) private var useCalendar = true
    @AppStorage(Pref.record) private var record = true
    @AppStorage(Pref.lock) private var lock = false
    @AppStorage(Pref.encrypt) private var encrypt = true
    @AppStorage(Pref.storagePath) private var storagePath = ""

    @State private var locales: [Locale] = []
    @State private var feedKind: ICSFeed.Kind?
    @State private var pending: PendingStorage?
    @State private var storageError: String?

    struct PendingStorage: Identifiable {
        let location: LibraryStore.Location
        let path: String?
        let encrypt: Bool
        var id: String { "\(location.rawValue)|\(path ?? "")|\(encrypt)" }
    }

    @State private var section: SettingsSection?
    @AppStorage("ai.provider") private var preferredAI = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let section {
                    sectionPage(section)
                } else {
                    mainPage
                }
            }
            .uiMaxWidth(720)
            .frame(maxWidth: .infinity)
            .uiPadding(.horizontal, 24)
            .uiPadding(.top, 6)
            .uiPadding(.bottom, 30)
            .id(section)
        }
        .onAppear {
            if let s = state.settingsSection { section = s; state.settingsSection = nil }
            if Demo.page == "ai" { section = .ai }
        }
        .onChange(of: state.settingsSection) { _, s in if let s { section = s; state.settingsSection = nil } }
        .task { locales = await Transcriber.supportedLocales() }
        .sheet(item: $feedKind) { k in FeedSheet(kind: k).environmentObject(schedule).environmentObject(state) }
        .onChange(of: schedule.macAccess) { _, ok in if ok && schedule.useMac { state.offerSubjectImport() } }
        .sheet(item: $pending) { p in CodeSheet(pending: p).environmentObject(library) }
    }

    // MARK: - L'essentiel d'abord

    private var mainPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Réglages").uiFont(26, weight: .bold)
                Text("Les réglages de tous les jours. Le reste est rangé par thème dans « Plus de réglages ».")
                    .uiFont(12.5).foregroundStyle(.secondary)
            }
            Card {
                SettingRow(title: "Apparence") {
                    PillPicker(options: [("light", "Clair"), ("dark", "Sombre"), ("system", "Auto")], selection: $theme)
                }
                localeRow
                SettingRow(title: "Amplifier le micro", detail: "Pour un cours en amphi") {
                    PillPicker(options: MicBoost.choices, selection: $micBoost)
                }
                SettingRow(title: "IA par défaut", detail: AIProvider.ready.isEmpty ? "Aucune IA prête pour l'instant" : nil) {
                    if AIProvider.ready.isEmpty {
                        Button("Configurer") { section = .ai }.buttonStyle(OutlineButton(compact: true))
                    } else {
                        Picker("", selection: Binding(get: { AIProvider.preferred?.rawValue ?? "" }, set: { preferredAI = $0 })) {
                            ForEach(AIProvider.ready) { p in Text(p.short).tag(p.rawValue) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                SettingRow(title: "Emploi du temps", detail: calendarSummary) {
                    Button("Gérer") { section = .calendar }.buttonStyle(OutlineButton(compact: true))
                }
                SettingRow(title: "Où sont mes cours", detail: storageSummary) {
                    Button("Changer") { section = .storage }.buttonStyle(OutlineButton(compact: true))
                }
            }
            Text("PLUS DE RÉGLAGES").uiFont(11.5, weight: .semibold).tracking(0.6).foregroundStyle(.secondary)
                .uiPadding(.top, 6).uiPadding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(Array(SettingsSection.allCases.enumerated()), id: \.element) { i, sec in
                    if i > 0 { Rectangle().fill(Color.line).frame(height: 1).uiPadding(.leading, 50) }
                    Button { section = sec } label: {
                        HStack(spacing: 12) {
                            Image(systemName: sec.icon)
                                .uiFont(12.5, weight: .semibold)
                                .foregroundStyle(.white)
                                .uiFrame(width: 26, height: 26)
                                .background(sec.color, in: RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sec.title).uiFont(13.5, weight: .medium)
                                Text(sec.subtitle).uiFont(11.5).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").uiFont(12, weight: .semibold).foregroundStyle(.tertiary)
                        }
                        .uiPadding(.horizontal, 14)
                        .uiPadding(.vertical, 10)
                        .contentShape(Rectangle())
                        .hoverFill(Rectangle(), 0.04)
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .background(Color.page, in: RoundedRectangle(cornerRadius: 16))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.line))
            Text("Tout est optionnel : par défaut, rien ne quitte ce Mac.")
                .uiFont(12).foregroundStyle(.secondary).uiPadding(.leading, 4)
        }
    }

    private var calendarSummary: String {
        var parts: [String] = []
        if schedule.useMac && schedule.macAccess { parts.append("calendriers du Mac") }
        if !schedule.feeds.isEmpty { parts.append("\(schedule.feeds.count) lien\(schedule.feeds.count > 1 ? "s" : "") d'agenda") }
        return parts.isEmpty ? "Pas encore relié" : "Relié : " + parts.joined(separator: " et ")
    }

    private var storageSummary: String {
        switch library.location {
        case .local: return "Sur ce Mac"
        case .icloud: return "iCloud Drive" + (library.encrypted ? ", chiffrés" : "")
        case .custom: return (storagePath.isEmpty ? "Autre dossier" : (storagePath as NSString).lastPathComponent) + (library.encrypted ? ", chiffrés" : "")
        }
    }

    private var localeRow: some View {
        SettingRow(title: "Langue des cours") {
            Picker("", selection: $localeID) {
                if locales.isEmpty { Text("Français").tag("fr-FR") }
                ForEach(locales, id: \.self) { l in
                    Text(Locale.current.localizedString(forIdentifier: l.identifier)?.capitalized ?? l.identifier).tag(l.identifier(.bcp47))
                }
            }
            .labelsHidden().uiFrame(width: 180)
        }
    }

    @ViewBuilder private func sectionPage(_ sec: SettingsSection) -> some View {
        Button { section = nil } label: {
            Label("Réglages", systemImage: "chevron.left").uiFont(13, weight: .medium)
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(.secondary)
        HStack(spacing: 12) {
            Image(systemName: sec.icon)
                .uiFont(15, weight: .semibold).foregroundStyle(.white)
                .uiFrame(width: 34, height: 34)
                .background(sec.color, in: RoundedRectangle(cornerRadius: 9))
            Text(sec.title).uiFont(24, weight: .bold)
        }
        switch sec {
        case .general:
            appearance
            UpdatesCard()
            HStack {
                Text("Revoir la présentation du premier lancement").uiFont(12.5).foregroundStyle(.secondary)
                Spacer()
                Button("Revoir") { UserDefaults.standard.set(false, forKey: "onboarded2") }.buttonStyle(OutlineButton(compact: true))
            }
        case .transcription: transcription
        case .organize:
            subjects
            KindsCard()
            Card {
                SettingRow(title: "Un document Word par dossier",
                           detail: "Dans chaque matière (et chaque type), un document qui enchaîne les cours mis en page, chacun à la suite du précédent. Il se met à jour tout seul.") {
                    Toggle("", isOn: $courseDocument).toggleStyle(.switch).labelsHidden()
                        .onChange(of: courseDocument) { _, _ in library.scheduleDocuments() }
                }
            }
        case .calendar: calendars
        case .ai: AISettingsCard()
        case .storage:
            storage
            privacy
        }
    }

    // MARK: - Apparence

    private var appearance: some View {
        Card {
            Text("Apparence").uiFont(15, weight: .semibold)
            HStack(spacing: 10) {
                ThemeOption(value: "light", label: "Clair", selection: $theme)
                ThemeOption(value: "dark", label: "Sombre", selection: $theme)
                ThemeOption(value: "system", label: "Comme le Mac", selection: $theme)
            }
            SettingRow(title: "Taille de l'interface", detail: "« Suit la fenêtre » : tout grandit quand tu agrandis la fenêtre") {
                Picker("", selection: $uiScale) {
                    ForEach(UIScale.choices, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(title: "Taille du texte des cours") {
                Picker("", selection: $textSize) {
                    Text("Petite").tag(0)
                    Text("Moyenne").tag(1)
                    Text("Grande").tag(2)
                }
                .labelsHidden().fixedSize()
            }
        }
    }

    // MARK: - Transcription

    private var transcription: some View {
        Card {
            Text("Transcription").uiFont(15, weight: .semibold)
            SettingRow(title: "Langue des cours") {
                Picker("", selection: $localeID) {
                    if locales.isEmpty { Text("Français").tag("fr-FR") }
                    ForEach(locales, id: \.self) { l in
                        Text(Locale.current.localizedString(forIdentifier: l.identifier)?.capitalized ?? l.identifier).tag(l.identifier(.bcp47))
                    }
                }
                .labelsHidden().uiFrame(width: 180)
            }
            SettingRow(title: "Amplifier le micro", detail: "Monte le son quand la voix arrive faiblement (fond d'amphi), le laisse tel quel sinon") {
                PillPicker(options: MicBoost.choices, selection: $micBoost)
            }
            SettingRow(title: "Cours en différé", detail: "Dans le navigateur intégré") {
                Picker("", selection: $browserSpeed) {
                    Text("Le plus rapide").tag(0.0)
                    Text("Direct (×1)").tag(1.0)
                    Text("Lecture ×2").tag(2.0)
                    Text("Lecture ×3").tag(3.0)
                    Text("Lecture ×4").tag(4.0)
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(title: "Nommer et ranger les cours après analyse", detail: Analyzer.modelStatus) {
                Picker("", selection: $naming) {
                    Text("Renommer et me proposer le rangement").tag("propose")
                    Text("Tout faire automatiquement").tag("auto")
                    Text("Désactivé").tag("off")
                }
                .labelsHidden().fixedSize()
            }
            SettingRow(title: "Utiliser l'emploi du temps pour ranger") {
                Toggle("", isOn: $useCalendar).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            SettingRow(title: "Garder l'audio pour le réécouter") {
                Toggle("", isOn: $record).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
    }

    // MARK: - Confidentialité

    private var privacy: some View {
        Card {
            Label("Confidentialité", systemImage: "lock").uiFont(15, weight: .semibold)
            Text("La transcription et l'analyse se font toujours sur ce Mac. L'agenda et le cloud ne sont utilisés que si tu les actives.")
                .uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SettingRow(title: "Verrouiller l'app avec Touch ID", detail: "Au lancement, et après 5 min d'absence") {
                Toggle("", isOn: Binding(get: { lock }, set: { on in
                    if on {
                        Task { if await state.confirmIdentity() { lock = true } }
                    } else {
                        lock = false
                    }
                }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
        }
    }

    // MARK: - Matières

    private var subjects: some View {
        Card {
            Text("Matières").uiFont(15, weight: .semibold)
            FlowLayout(spacing: 6) {
                ForEach(library.roots) { s in SubjectChip(subject: s) }
                Button("+ Ajouter") { state.newSubject() }.buttonStyle(ChipButton())
            }
            Text("Clique sur une matière pour changer son nom, sa couleur, son icône et ses mots-clés. Passe dessus pour faire apparaître la poubelle.")
                .uiFont(12).foregroundStyle(.secondary)
            if schedule.isConfigured {
                Button("Créer les matières depuis l'emploi du temps") { state.offerSubjectImport(quiet: false) }
                    .buttonStyle(OutlineButton(compact: true))
            }
        }
    }

    // MARK: - Emploi du temps

    private var calendars: some View {
        Card {
            HStack {
                Text("Emploi du temps").uiFont(15, weight: .semibold)
                Spacer()
                if schedule.syncing { ProgressView().controlSize(.small) }
                else if !schedule.feeds.isEmpty {
                    Button("Synchroniser") { Task { await schedule.sync() } }.buttonStyle(OutlineButton(compact: true))
                }
            }
            SettingRow(title: "Calendriers du Mac", detail: "Comptes ajoutés dans Réglages Système › Comptes Internet") {
                PrivateBadge()
                Toggle("", isOn: $schedule.useMac).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            if schedule.useMac && schedule.macDenied {
                HStack {
                    Text("Accès refusé par macOS.").uiFont(12).foregroundStyle(.orange)
                    Button("Ouvrir les réglages") {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(u) }
                    }
                    .buttonStyle(.link).uiFont(12)
                }
            }
            ForEach(ICSFeed.Kind.allCases) { kind in
                let connected = schedule.feeds.filter { $0.kind == kind }
                ForEach(connected) { f in
                    SettingRow(title: f.name, detail: f.error ?? "\(f.eventCount) créneaux · synchronisé \(f.lastSync.map { ScheduleStore.ago($0) } ?? "jamais")") {
                        Text(f.error == nil ? "Connecté" : "Erreur").uiFont(12).foregroundStyle(f.error == nil ? .green : .orange)
                        Button("Déconnecter") { schedule.remove(f) }.buttonStyle(OutlineButton(compact: true))
                    }
                }
                if connected.isEmpty || kind == .other {
                    SettingRow(title: kind == .other && !connected.isEmpty ? "Autre lien iCal" : kind.label) {
                        Button(kind == .other ? "Ajouter" : "Connecter") { feedKind = kind }.buttonStyle(OutlineButton(compact: true))
                    }
                }
            }
        }
    }

    // MARK: - Stockage

    private var storage: some View {
        Card {
            Text("Stockage des cours").uiFont(15, weight: .semibold)
            VStack(spacing: 2) {
                StorageOption(title: "Sur ce Mac uniquement", detail: "Par défaut", badge: true,
                              selected: library.location == .local) { choose(.local, path: nil) }
                StorageOption(title: "iCloud Drive",
                              detail: LibraryStore.iCloudDrive() == nil ? "iCloud Drive n'est pas activé sur ce Mac" : "Retrouve tes cours sur tes autres Mac",
                              selected: library.location == .icloud) { choose(.icloud, path: nil) }
                StorageOption(title: "Autre dossier cloud",
                              detail: library.location == .custom && !storagePath.isEmpty ? storagePath : "Google Drive, Dropbox, OneDrive…",
                              selected: library.location == .custom) { pickFolder() }
            }
            .disabled(library.moving)
            SettingRow(title: "Chiffrer les cours envoyés dans le cloud", detail: library.location == .local ? "Utile seulement avec un stockage cloud" : (library.encrypted ? "Chiffré (AES-256), code gardé dans le trousseau" : nil)) {
                Toggle("", isOn: Binding(get: { library.location != .local && encrypt }, set: { on in
                    choose(library.location, path: library.location == .custom ? storagePath : nil, encrypt: on)
                }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .disabled(library.location == .local || library.moving)
            }
            if library.moving {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(library.status).uiFont(12.5) }
            } else if !library.status.isEmpty {
                Text(library.status).uiFont(12.5).foregroundStyle(.secondary)
            }
            if let storageError { Text(storageError).uiFont(12.5).foregroundStyle(.red) }
            if library.needsCode { CodeCard() }
            if library.unreadable > 0 && !library.needsCode {
                Text("\(library.unreadable) cours chiffrés ne s'ouvrent pas avec le code de ce Mac.").uiFont(12.5).foregroundStyle(.orange)
            }
            SettingRow(title: "Dossier des cours", detail: "Un dossier par matière et par type ; dans chaque cours, l'enregistrement et la transcription") {
                Button("Ouvrir dans le Finder") { NSWorkspace.shared.open(library.root) }.buttonStyle(OutlineButton(compact: true))
            }
            SettingRow(title: "Fin d'année", detail: "Met l'année de côté, bien rangée, et repart de zéro pour la nouvelle") {
                Button("Archiver l'année…") { archiving = true }.buttonStyle(OutlineButton(compact: true))
            }
        }
        .sheet(isPresented: $archiving) { ArchiveYearSheet().environmentObject(library).environmentObject(state) }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choisir"
        panel.message = "Choisis le dossier synchronisé (Google Drive, Dropbox, OneDrive…) où ranger tes cours."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        choose(.custom, path: url.path)
    }

    private func choose(_ loc: LibraryStore.Location, path: String?, encrypt wanted: Bool? = nil) {
        storageError = nil
        let enc = wanted ?? encrypt
        if loc == library.location, loc != .custom || path == storagePath, wanted == nil { return }
        if loc != .local && enc {
            pending = PendingStorage(location: loc, path: path, encrypt: true)
            return
        }
        Task {
            do { try await library.relocate(to: loc, customPath: path, encrypt: enc) }
            catch { storageError = error.localizedDescription }
        }
    }
}

struct PrivateBadge: View {
    var body: some View {
        Text("Privé")
            .uiFont(10.5, weight: .semibold)
            .uiPadding(.horizontal, 7).uiPadding(.vertical, 2)
            .background(Color.green.opacity(0.14), in: Capsule())
            .foregroundStyle(Color.green)
    }
}

struct ThemeOption: View {
    let value: String
    let label: String
    @Binding var selection: String
    var body: some View {
        Button { selection = value } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .topLeading) {
                    switch value {
                    case "light": Color.white
                    case "dark": Color(hex: "#151515")
                    default: HStack(spacing: 0) { Color.white; Color(hex: "#151515") }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(Color.gray.opacity(0.8)).uiFrame(width: 34, height: 6)
                        Capsule().fill(Color.gray.opacity(0.35)).uiFrame(width: 60, height: 6)
                        Capsule().fill(Color.gray.opacity(0.35)).uiFrame(width: 46, height: 6)
                    }
                    .uiPadding(8)
                }
                .uiHeight(54)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selection == value ? Color.primary : Color.line, lineWidth: selection == value ? 2 : 1))
                Text(label).uiFont(12.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .frame(maxWidth: .infinity)
    }
}

struct StorageOption: View {
    let title: String
    let detail: String
    var badge = false
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .uiPadding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).uiFont(13.5)
                        if badge { PrivateBadge() }
                    }
                    Text(detail).uiFont(12).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }
            .uiPadding(8)
            .background(selected ? Color.soft : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

/// Relier un calendrier par son adresse iCal, puis proposer les matières trouvées.
struct FeedSheet: View {
    let kind: ICSFeed.Kind
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeedForm(kind: kind) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { state.offerSubjectImport() }
            }
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }.buttonStyle(OutlineButton())
            }
        }
        .uiPadding(24)
        .uiFrame(width: 520)
    }
}

/// Code de chiffrement : création (premier Mac) ou saisie (Mac suivant), puis déplacement des cours.
struct CodeSheet: View {
    let pending: SettingsView.PendingStorage
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var busy = false

    private var root: URL? { LibraryStore.resolve(pending.location, customPath: pending.path) }
    private var existing: Bool { root.flatMap { Vault.header(in: $0) } != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "Code de chiffrement" : "Choisis un code de chiffrement").uiFont(18, weight: .bold)
            Text(existing
                 ? "Des cours chiffrés existent déjà à cet endroit. Entre le code choisi sur ton autre Mac."
                 : "Tes cours seront chiffrés sur ce Mac avant d'être envoyés : le service de stockage ne peut pas les lire. Il faudra ce même code sur tes autres Mac.")
                .uiFont(13).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Code (8 caractères ou plus)", text: $code).textFieldStyle(.roundedBorder)
            if !existing {
                SecureField("Répète le code", text: $confirm).textFieldStyle(.roundedBorder)
                Label("Sans ce code, personne (ni toi) ne pourra relire les cours chiffrés. Note-le en lieu sûr.", systemImage: "exclamationmark.triangle")
                    .uiFont(12).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let error { Text(error).uiFont(12.5).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton())
                Button(busy ? "Chiffrement…" : "Chiffrer et ranger", action: go)
                    .buttonStyle(PrimaryButton())
                    .disabled(busy || code.count < 8 || (!existing && code != confirm))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .uiPadding(24)
        .uiFrame(width: 460)
    }

    private func go() {
        guard let root else {
            error = pending.location == .icloud ? "iCloud Drive n'est pas activé sur ce Mac." : "Dossier introuvable."
            return
        }
        do {
            try Vault.unlock(code: code, root: root)
        } catch {
            self.error = error.localizedDescription
            return
        }
        busy = true
        Task {
            do {
                try await library.relocate(to: pending.location, customPath: pending.path, encrypt: true)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}



/// Types de séances (CM, TD, TP, Conférence…) : ajout et suppression.
struct KindsCard: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @State private var kinds = Kinds.all
    @State private var form: KindFormMode?
    var body: some View {
        Card {
            Text("Types de séances").uiFont(15, weight: .semibold)
            FlowLayout(spacing: 6) {
                ForEach(kinds, id: \.self) { k in
                    HStack(spacing: 5) {
                        Text(k)
                        if kinds.count > 1 {
                            Button { kinds.removeAll { $0 == k }; Kinds.set(kinds) } label: {
                                Image(systemName: "xmark").uiFont(9, weight: .bold)
                            }
                            .buttonStyle(PressStyle()).foregroundStyle(.secondary)
                        }
                    }
                    .uiFont(12.5)
                    .uiPadding(.horizontal, 10)
                    .uiHeight(28)
                    .background(Color.soft, in: Capsule())
                }
                Button("+ Nouveau type") { form = .new }.buttonStyle(ChipButton())
            }
            Text("Par ex. TP, Conférence, Séminaire, Colle. Les dossiers d'une matière qui portent le nom d'un type reçoivent automatiquement ses cours.")
                .uiFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !library.roots.isEmpty {
                Button("Créer des sous-dossiers par type dans les matières…") { form = .folders }
                    .buttonStyle(OutlineButton(compact: true))
            }
        }
        .onAppear { kinds = Kinds.all }
        .sheet(item: $form) { mode in
            KindForm(existing: mode == .folders) { _ in form = nil; kinds = Kinds.all }
                .environmentObject(library).environmentObject(state)
        }
    }
}

enum KindFormMode: String, Identifiable {
    case new, folders
    var id: String { rawValue }
}

/// Réglages › Mises à jour.
struct UpdatesCard: View {
    @EnvironmentObject var updater: Updater
    @AppStorage(Pref.autoUpdate) private var auto = true

    var body: some View {
        Card {
            Text("Mises à jour").uiFont(15, weight: .semibold)
            SettingRow(title: "Mettre à jour automatiquement",
                       detail: "Plume vérifie sur GitHub s'il y a une nouvelle version, la télécharge et l'installe quand tu la quittes. Seul GitHub est contacté ; rien d'autre n'est envoyé.") {
                Toggle("", isOn: $auto).toggleStyle(.switch).labelsHidden()
            }
            HStack(spacing: 10) {
                Text("Version \(updater.currentBuild)").uiFont(12.5).foregroundStyle(.secondary)
                status
                Spacer()
                switch updater.phase {
                case .ready:
                    Button("Redémarrer pour installer") { updater.install(relaunch: true) }.buttonStyle(PrimaryButton())
                case .checking, .downloading:
                    ProgressView().controlSize(.small)
                default:
                    Button("Rechercher maintenant") { Task { await updater.check(manual: true) } }
                        .buttonStyle(OutlineButton(compact: true))
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.phase {
        case .checking: Text("· recherche…").uiFont(12.5).foregroundStyle(.secondary)
        case .downloading: Text("· téléchargement de la version \(updater.release?.build ?? 0)…").uiFont(12.5).foregroundStyle(.secondary)
        case .ready: Text("· version \(updater.release?.build ?? 0) prête").uiFont(12.5).foregroundStyle(.green)
        case .upToDate: Text("· à jour").uiFont(12.5).foregroundStyle(.secondary)
        case .failed(let m): Text("· \(m)").uiFont(12.5).foregroundStyle(.red).lineLimit(2)
        case .idle: EmptyView()
        }
    }
}

/// Thèmes des réglages (page « Plus de réglages »).
enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, transcription, organize, calendar, ai, storage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "Général"
        case .transcription: return "Transcription"
        case .organize: return "Rangement"
        case .calendar: return "Emploi du temps"
        case .ai: return "Intelligence artificielle"
        case .storage: return "Stockage et confidentialité"
        }
    }
    var subtitle: String {
        switch self {
        case .general: return "Apparence, taille, mises à jour"
        case .transcription: return "Langue, micro, différé, nom automatique"
        case .organize: return "Matières, types de séances"
        case .calendar: return "Calendriers du Mac, liens d'agenda"
        case .ai: return "Mise en page des cours"
        case .storage: return "Emplacement, chiffrement, Touch ID, archives"
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .transcription: return "mic"
        case .organize: return "folder"
        case .calendar: return "calendar"
        case .ai: return "sparkles"
        case .storage: return "lock"
        }
    }
    var color: Color {
        switch self {
        case .general: return Color(hex: "#6b7280")
        case .transcription: return Color(hex: "#ef4444")
        case .organize: return Color(hex: "#f59e0b")
        case .calendar: return Color(hex: "#3b82f6")
        case .ai: return Color(hex: "#8b5cf6")
        case .storage: return Color(hex: "#10b981")
        }
    }
}
