import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(NoiseMode.key) private var noiseRaw = NoiseMode.plume.rawValue
    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage(Pref.textSize) private var textSize = 1
    @AppStorage(Pref.uiScale) private var uiScale = "auto"
    @State private var archiving = false
    @State private var managing: ManageSheet?
    @AppStorage(Pref.locale) private var localeID = "fr-FR"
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


    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Réglages").uiFont(26, weight: .bold)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            leftColumn.frame(minWidth: 400)
                            rightColumn.frame(minWidth: 400)
                        }
                        VStack(spacing: 14) {
                            leftColumn
                            rightColumn
                        }
                    }
                    DeleteAllCard()
                    HStack {
                        Text("Tout est optionnel : par défaut, rien ne quitte ce Mac.").uiFont(12).foregroundStyle(.secondary)
                        Spacer()
                        Button("Revoir la présentation") { UserDefaults.standard.set(false, forKey: "onboarded2") }
                            .buttonStyle(OutlineButton(compact: true))
                    }
                }
                .uiMaxWidth(1060)
                .frame(maxWidth: .infinity)
                .uiPadding(.horizontal, 24)
                .uiPadding(.top, 6)
                .uiPadding(.bottom, 30)
            }
            .onAppear {
                let target = state.settingsSection ?? (Demo.page == "ai" ? .ai : nil)
                state.settingsSection = nil
                if let target {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .top) }
                    }
                }
            }
            .onChange(of: state.settingsSection) { _, t in
                if let t {
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(t, anchor: .top) }
                    state.settingsSection = nil
                }
            }
        }
        .task { locales = await Transcriber.supportedLocales() }
    }

    // Ordre : l'app, puis les cours (matières, emploi du temps), la mise en forme, le stockage, la fin d'année ;
    // en bas, sur toute la largeur : mises à jour, puis suppression des données.
    private var leftColumn: some View {
        VStack(spacing: 14) {
            general.id(SettingsSection.general)
            subjects.id(SettingsSection.organize)
            calendars.id(SettingsSection.calendar)
        }
    }

    private var rightColumn: some View {
        VStack(spacing: 14) {
            AISettingsCard().id(SettingsSection.ai)
            RevisionSettingsCard().id(SettingsSection.revision)
            storage.id(SettingsSection.storage)
        }
    }


    // MARK: - Apparence

    private var general: some View {
        Card {
            Text("Général").uiFont(15, weight: .semibold)
            HStack(spacing: 10) {
                ThemeOption(value: "light", label: "Clair", selection: $theme)
                ThemeOption(value: "dark", label: "Sombre", selection: $theme)
                ThemeOption(value: "system", label: "Comme le Mac", selection: $theme)
            }
            SettingRow(title: "Taille de l'interface", info: "« Suit la fenêtre » : tout grandit quand tu agrandis la fenêtre et rapetisse quand tu la réduis. Sinon, une taille fixe.") {
                ChoiceMenu(selection: $uiScale, options: UIScale.choices.map { ($0.0, $0.1) })
            }
            SettingRow(title: "Taille du texte des cours", info: "Taille du texte dans la page de lecture d'un cours.") {
                ChoiceMenu(selection: $textSize, options: [(0, "Petite"), (1, "Moyenne"), (2, "Grande")])
            }
            SettingRow(title: "Langue des cours", info: "La langue parlée pendant tes cours : la transcription s'y adapte.") {
                ChoiceMenu(selection: $localeID,
                           options: locales.isEmpty ? [("fr-FR", "Français")]
                                : locales.map { l in (l.identifier(.bcp47), Locale.current.localizedString(forIdentifier: l.identifier)?.capitalized ?? l.identifier) })
            }
            SettingRow(title: "Réduction du bruit (micro)",
                       detail: (NoiseMode(rawValue: noiseRaw) ?? .plume).detail,
                       info: "S'applique au prochain enregistrement au micro. Le son des cours en ligne n'est pas touché. Le plus efficace reste de placer le Mac (ou un micro) près du prof.") {
                ChoiceMenu(selection: $noiseRaw, options: NoiseMode.allCases.map { ($0.rawValue, $0.label) })
            }
            UpdatesRow()
        }
    }

    // MARK: - Matières, types et fin d'année (trois lignes ; le détail dans des fenêtres)

    private var subjects: some View {
        Card {
            Text("Matières et année").uiFont(15, weight: .semibold)
            SettingRow(title: "Matières", info: "Tes matières : nom, couleur, et les mots qui servent à reconnaître leurs cours dans l'emploi du temps et dans le texte.") {
                Text(library.roots.isEmpty ? "aucune" : (library.roots.count == 1 ? "1 matière" : "\(library.roots.count) matières"))
                    .uiFont(12.5).foregroundStyle(.secondary)
                Button("Gérer…") { managing = .subjects }.buttonStyle(OutlineButton(compact: true))
            }
            SettingRow(title: "Fin de semestre ou d'année", detail: "Mets le semestre ou l'année de côté et repars de zéro. Rien n'est effacé.",
                       info: "Tous les cours passent dans les archives, rangés comme aujourd'hui. Tu peux les rouvrir ou les remettre à tout moment.") {
                if !library.archiveLabels.isEmpty {
                    Menu("Archives") {
                        ForEach(library.archiveLabels, id: \.self) { y in Button("Année \(y)") { state.go(.archive(y)) } }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                Button("Archiver…") { archiving = true }.buttonStyle(OutlineButton(compact: true))
            }
        }
        .sheet(isPresented: $archiving) { ArchiveYearSheet().environmentObject(library).environmentObject(state) }
        .sheet(item: $managing) { m in
            Group {
                switch m {
                case .subjects: SubjectsSheet()
                case .kinds: KindsSheet()
                }
            }
            .environmentObject(library).environmentObject(state).environmentObject(schedule)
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
            SettingRow(title: "Calendriers du Mac", info: "Les calendriers déjà sur ton Mac (iCloud, Google, Exchange… ajoutés dans Réglages Système › Comptes Internet).") {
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
            Text("Stockage et sécurité").uiFont(15, weight: .semibold)
            Text("La transcription et l'analyse se font toujours sur ce Mac. Le cloud n'est utilisé que si tu le choisis.")
                .uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            SettingRow(title: "Chiffrer les cours envoyés dans le cloud", detail: library.location == .local ? "Utile seulement avec un stockage cloud" : (library.encrypted ? "Chiffré (AES-256), code gardé dans le trousseau" : nil),
                       info: "Avec iCloud ou un autre dossier synchronisé : les cours sont chiffrés avant de partir, avec un code que toi seul connais. Les noms des dossiers restent lisibles.") {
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
            SettingRow(title: "Dossier des cours", info: "Un dossier par matière et par type ; dans chaque cours, l'enregistrement et la transcription.") {
                Button("Ouvrir dans le Finder") { NSWorkspace.shared.open(library.root) }.buttonStyle(OutlineButton(compact: true))
            }

        }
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
    /// Dans la carte des matières : sans cadre à elle.
    var embedded = false
    var body: some View {
        if embedded {
            VStack(alignment: .leading, spacing: 10) { content }
        } else {
            Card { content }
        }
    }

    @ViewBuilder private var content: some View {
        Group {
            Text("Types de séances").uiFont(embedded ? 13.5 : 15, weight: .semibold)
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
/// Réglages › Général : les mises à jour en une ligne.
struct UpdatesRow: View {
    @EnvironmentObject var updater: Updater
    @AppStorage(Pref.autoUpdate) private var auto = true

    var body: some View {
        SettingRow(title: "Mises à jour", detail: line,
                   info: "Plume vérifie sur GitHub s'il y a une nouvelle version, la télécharge et l'installe quand tu la quittes. Seul GitHub est contacté ; rien d'autre n'est envoyé. Décoche « Auto » pour ne le faire qu'à la demande.") {
            switch updater.phase {
            case .ready:
                Button("Redémarrer") { updater.installLatest(relaunch: true) }.buttonStyle(PrimaryButton(compact: true))
            case .checking, .downloading:
                ProgressView().controlSize(.small)
            default:
                Button { Task { await updater.check(manual: true) } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(OutlineButton(compact: true))
                    .help("Rechercher une mise à jour")
            }
            Toggle("Auto", isOn: $auto).toggleStyle(.checkbox).uiFont(12.5)
        }
    }

    private var line: String {
        let v = "Version \(updater.currentBuild)"
        switch updater.phase {
        case .checking: return v + " · recherche…"
        case .downloading: return v + " · téléchargement de la version \(updater.release?.build ?? 0)…"
        case .ready: return v + " · version \(updater.release?.build ?? 0) prête"
        case .upToDate: return v + " · à jour"
        case .failed(let m): return v + " · " + m
        case .idle: return v
        }
    }
}

/// Thèmes des réglages (page « Plus de réglages »).
enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, transcription, organize, calendar, ai, revision, storage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "Général"
        case .transcription: return "Transcription"
        case .organize: return "Rangement"
        case .calendar: return "Emploi du temps"
        case .ai: return "Intelligence artificielle"
        case .revision: return "Révision"
        case .storage: return "Stockage et confidentialité"
        }
    }
    var subtitle: String {
        switch self {
        case .general: return "Apparence, taille, mises à jour"
        case .transcription: return "Langue, micro, différé, nom automatique"
        case .organize: return "Matières, types de séances"
        case .calendar: return "Calendriers du Mac, liens d'agenda"
        case .ai: return "Mise au propre des cours"
        case .revision: return "Espacement, recto / verso, tes ajouts"
        case .storage: return "Emplacement, chiffrement"
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .transcription: return "mic"
        case .organize: return "folder"
        case .calendar: return "calendar"
        case .ai: return "sparkles"
        case .revision: return "rectangle.on.rectangle.angled"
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
        case .revision: return Color(hex: "#047857")
        case .storage: return Color(hex: "#10b981")
        }
    }
}


/// Tout en bas des réglages : effacer toutes les données de Plume, avec une double confirmation.
struct DeleteAllCard: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @State private var asking = false
    var body: some View {
        Card {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "trash.fill")
                    .uiFont(15)
                    .foregroundStyle(.white)
                    .uiFrame(width: 34, height: 34)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Supprimer toutes les données").uiFont(15, weight: .semibold).foregroundStyle(Color.red)
                    Text("Remet Plume comme au premier lancement. Les cours partent à la Corbeille.")
                        .uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Button("Supprimer…") { asking = true }
                    .buttonStyle(OutlineButton())
                    .foregroundStyle(Color.red)
                    .fixedSize()
            }
        }
        .sheet(isPresented: $asking) { DeleteAllSheet().environmentObject(library).environmentObject(controller) }
    }
}

struct DeleteAllSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var working = false
    private let word = "SUPPRIMER"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Supprimer toutes les données ?", systemImage: "exclamationmark.triangle.fill")
                .uiFont(18, weight: .bold)
                .foregroundStyle(Color.red)
            VStack(alignment: .leading, spacing: 8) {
                item("tray.full", "Tous tes cours (\(library.sessions.count + library.archivedSessions.count)), avec leurs enregistrements, les archives, les matières et les types",
                     "partent à la Corbeille du Mac : récupérables tant que tu ne la vides pas")
                item("key", "Les clés d'IA et la clé de chiffrement des cours", "effacées du trousseau ; des cours chiffrés remis de la Corbeille ne seraient plus lisibles")
                item("globe", "Les connexions aux sites (IA avec ton compte, ENT)", "effacées")
                item("gearshape", "Tous les réglages", "effacés ; Plume redémarre comme au premier lancement")
            }
            if !Wipe.folders(library).isEmpty {
                Text(Wipe.folders(library).map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }.joined(separator: "\n"))
                    .uiFont(11.5).foregroundStyle(.secondary).textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Pour confirmer, tape \(word) :").uiFont(13)
                TextField(word, text: $typed)
                    .textFieldStyle(.roundedBorder)
                    .uiFrame(width: 220)
                    .onSubmit { if ready { Task { await go() } } }
            }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(OutlineButton())
                Button(working ? "Suppression…" : "Tout supprimer") { Task { await go() } }
                    .buttonStyle(PrimaryButton(tint: .red))
                    .disabled(!ready || working)
            }
        }
        .uiPadding(24)
        .uiFrame(width: 540)
    }

    private var ready: Bool { typed.trimmingCharacters(in: .whitespaces).uppercased() == word }

    private func item(_ icon: String, _ what: String, _ fate: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).uiFont(13).foregroundStyle(.secondary).uiFrame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(what).uiFont(13)
                Text(fate).uiFont(11.5).foregroundStyle(.secondary)
            }
        }
    }

    private func go() async {
        guard ready, !working else { return }
        working = true
        await Wipe.everything(library: library, controller: controller)
    }
}


enum ManageSheet: String, Identifiable { case subjects, kinds; var id: String { rawValue } }

/// Réglages › Matières › Gérer… : la liste des matières, une par ligne.
struct SubjectsSheet: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @EnvironmentObject var schedule: ScheduleStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Subject?
    @State private var deleting: Subject?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Matières").uiFont(18, weight: .bold)
                Spacer()
                Button("+ Ajouter") { editing = newSubject() }.buttonStyle(OutlineButton(compact: true))
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(library.roots) { s in line(s) }
                    if library.roots.isEmpty {
                        Text("Aucune matière pour l'instant.").uiFont(12.5).foregroundStyle(.secondary).uiPadding(.vertical, 10)
                    }
                }
            }
            .frame(maxHeight: 380)
            HStack {
                if schedule.isConfigured {
                    Button("Créer depuis l'emploi du temps") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { state.offerSubjectImport(quiet: false) }
                    }
                        .buttonStyle(OutlineButton(compact: true))
                }
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButton(compact: true))
            }
        }
        .uiPadding(22)
        .uiFrame(width: 480)
        .sheet(item: $editing) { s in SubjectEditor(subject: s).environmentObject(library).environmentObject(state) }
        .confirmationDialog("Supprimer la matière « \(deleting?.name ?? "") » ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Supprimer", role: .destructive) { if let d = deleting { library.deleteSubject(d) }; deleting = nil }
            Button("Annuler", role: .cancel) { deleting = nil }
        } message: {
            Text("Ses cours restent dans Plume, dans « À ranger ».")
        }
    }

    private func line(_ s: Subject) -> some View {
        let n = library.sessions.filter { library.root(of: $0.subjectID)?.id == s.id }.count
        return SubjectLine(subject: s, count: n, edit: { editing = s }, delete: { deleting = s })
    }

    private func newSubject() -> Subject {
        let used = Set(library.roots.map(\.colorHex))
        var s = Subject(name: "", colorHex: Subject.palette.first { !used.contains($0) } ?? Subject.palette[library.subjects.count % Subject.palette.count])
        s.semester = library.roots.last?.semester ?? "S1"
        return s
    }
}

private struct SubjectLine: View {
    let subject: Subject
    let count: Int
    let edit: () -> Void
    let delete: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 10) {
            Text(subject.name).uiFont(13.5).lineLimit(1)
            Spacer()
            if hover {
                Button("Modifier") { edit() }.buttonStyle(OutlineButton(compact: true))
                Button { delete() } label: { Image(systemName: "trash").uiFont(12) }
                    .buttonStyle(PressStyle()).foregroundStyle(.red).help("Supprimer la matière")
            } else {
                Text(count == 1 ? "1 cours" : "\(count) cours").uiFont(12).foregroundStyle(.secondary)
            }
        }
        .uiHeight(34)
        .contentShape(Rectangle())
        .onTapGesture { edit() }
        .onHover { hover = $0 }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}

/// Réglages › Types de séances › Gérer…
struct KindsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KindsCard(embedded: true)
            HStack {
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(PrimaryButton(compact: true))
            }
        }
        .uiPadding(22)
        .uiFrame(width: 480)
    }
}

// MARK: - Révision (proposition 218) : ce qui vaut pour tous les profils

struct RevisionSettingsCard: View {
    @State private var r = RevisionSettings.load()
    @State private var managing = false
    @State private var profiles = false

    var body: some View {
        Card {
            Text("Révision").uiFont(15, weight: .semibold)
            Text("Espacement des flashcards").uiFont(13.5)
            Segments(options: RevisionSettings.rhythms.map(\.1),
                     selection: Binding(get: { RevisionSettings.rhythms.first { $0.0 == r.rhythm }?.1 ?? "Perso" },
                                        set: { v in if let k = RevisionSettings.rhythms.first(where: { $0.1 == v })?.0 { r.apply(k) } }))
            VStack(alignment: .leading, spacing: 4) {
                Text("Une carte toujours « Moyen » reviendra :").uiFont(11.5).foregroundStyle(.secondary)
                RevisionTimeline(first: r.goodDays, growth: r.growth)
            }
            HStack(alignment: .top, spacing: 14) {
                delay("À revoir", Color(hex: "#dc2626"), $r.againMinutes, unit: "min", step: 1, range: 1...60)
                delay("Difficile", Color(hex: "#d97706"), $r.hardDays, unit: "j", step: 1, range: 1...30)
                delay("Moyen", Color(hex: "#2563eb"), $r.goodDays, unit: "j", step: 1, range: 1...60)
                delay("Facile", Color(hex: "#16a34a"), $r.easyDays, unit: "j", step: 1, range: 1...120)
                delay("puis ×", .secondary, $r.growth, unit: "", step: 0.5, range: 1.5...5)
            }
            Rectangle().fill(Color.line).frame(height: 1)
            SettingRow(title: "Recto / verso", detail: "Aussi dans l'autre sens") {
                Toggle("", isOn: $r.bothWays).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            SettingRow(title: "Tes ajouts") {
                let n = r.extraKinds.count + r.extraFocus.count + r.extraCardKinds.count
                Button(n == 0 ? "Gérer…" : "\(n) ajout\(n > 1 ? "s" : "") · Gérer…") { managing = true }
                    .buttonStyle(OutlineButton(compact: true))
            }
            SettingRow(title: "Profils de création", detail: "Nombre, difficulté, types, consignes") {
                Text(StudyProfiles.all().map(\.name).joined(separator: ", ")).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                Button("Gérer…") { profiles = true }.buttonStyle(OutlineButton(compact: true))
            }
        }
        .onChange(of: r) { _, v in v.save() }
        .sheet(isPresented: $managing, onDismiss: { r = RevisionSettings.load() }) { ExtrasSheet() }
        .sheet(isPresented: $profiles, onDismiss: { r = RevisionSettings.load() }) { StudySheet(tab: "Flashcards") }
    }

    /// « À revoir − 1 + min » ; changer un délai passe en « Perso ».
    private func delay(_ label: String, _ tint: Color, _ value: Binding<Double>, unit: String, step: Double, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).uiFont(11.5, weight: .semibold).foregroundStyle(tint)
            HStack(spacing: 4) {
                HStack(spacing: 0) {
                    Button { set(value, max(range.lowerBound, value.wrappedValue - step)) } label: { Text("−").uiFrame(width: 20, height: 26) }
                        .buttonStyle(PressStyle())
                    Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))))
                        .uiFont(13, weight: .medium).monospacedDigit().uiFrame(width: 30)
                    Button { set(value, min(range.upperBound, value.wrappedValue + step)) } label: { Text("+").uiFrame(width: 20, height: 26) }
                        .buttonStyle(PressStyle())
                }
                .uiFont(12, weight: .medium)
                .foregroundStyle(.secondary)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.line))
                if !unit.isEmpty { Text(unit).uiFont(11.5).foregroundStyle(.secondary) }
            }
        }
    }
    private func set(_ b: Binding<Double>, _ v: Double) { b.wrappedValue = v; r.rhythm = "perso" }
}

/// La frise : quand une carte toujours notée « Moyen » reviendra.
struct RevisionTimeline: View {
    let first: Double
    let growth: Double
    var body: some View {
        let gaps = (0..<4).map { first * pow(growth, Double($0)) }
        let total = gaps.reduce(0, +)
        GeometryReader { g in
            let w = g.size.width - 16
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.line).frame(height: 2).offset(y: 5)
                ForEach(0..<5, id: \.self) { i in
                    let x = i == 0 ? 0 : CGFloat(sqrt(gaps.prefix(i).reduce(0, +) / total)) * w
                    VStack(spacing: 3) {
                        Circle().fill(i == 0 ? Color.primary : Color(hex: "#2563eb")).frame(width: 11, height: 11)
                        Text(i == 0 ? "Aujourd'hui" : "+\(Int(gaps[i - 1].rounded())) j").uiFont(10.5).foregroundStyle(.secondary).fixedSize()
                    }
                    .frame(width: 70)
                    .offset(x: x - 27)
                }
            }
        }
        .uiFrame(height: 34)
        .uiPadding(.horizontal, 8)
    }
}

/// Tes types de questions, ciblages et types de cartes ajoutés : pour tous les profils.
struct ExtrasSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var r = RevisionSettings.load()
    @State private var adding: String?
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tes ajouts").uiFont(16, weight: .bold)
            group("Types de questions", "kinds", $r.extraKinds)
            group("Ciblages", "focus", $r.extraFocus)
            group("Types de cartes", "cards", $r.extraCardKinds)
            HStack {
                Spacer()
                Button("Terminé") { r.save(); dismiss() }.buttonStyle(PrimaryButton(compact: true)).keyboardShortcut(.defaultAction)
            }
        }
        .uiPadding(20)
        .uiFrame(width: 520)
    }

    private func group(_ title: String, _ key: String, _ list: Binding<[String]>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).uiFont(12).foregroundStyle(.secondary).frame(width: 130, alignment: .leading).uiPadding(.top, 5)
            WrapLayout(spacing: 6, lineSpacing: 6) {
                ForEach(list.wrappedValue, id: \.self) { c in
                    HStack(spacing: 6) {
                        Text(c).uiFont(12).lineLimit(1)
                        Button { list.wrappedValue.removeAll { $0 == c } } label: { Image(systemName: "xmark").uiFont(8.5, weight: .bold).foregroundStyle(.secondary) }
                            .buttonStyle(PressStyle()).help("Retirer « \(c) »")
                    }
                    .uiPadding(.horizontal, 10).uiFrame(height: 26)
                    .overlay(Capsule().stroke(Color.line))
                }
                if adding == key {
                    TextField("Nouveau…", text: $text)
                        .textFieldStyle(.plain).uiFont(12)
                        .uiPadding(.horizontal, 10).uiFrame(width: 150, height: 26)
                        .overlay(Capsule().stroke(Color.primary.opacity(0.5)))
                        .onSubmit {
                            let t = text.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty, !list.wrappedValue.contains(t) { list.wrappedValue.append(t) }
                            text = ""; adding = nil
                        }
                } else {
                    Button { text = ""; adding = key } label: {
                        Text("＋ Ajouter").uiFont(12).foregroundStyle(.secondary)
                            .uiPadding(.horizontal, 10).uiFrame(height: 26)
                            .overlay(Capsule().stroke(Color.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
    }
}
