import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var schedule: ScheduleStore

    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage(Pref.textSize) private var textSize = 1
    @AppStorage(Pref.locale) private var localeID = "fr-FR"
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Réglages").font(.system(size: 26, weight: .bold))
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 14) {
                        appearance
                        transcription
                        privacy
                    }
                    VStack(spacing: 14) {
                        subjects
                        calendars
                        storage
                    }
                }
                Text("Tout est optionnel : par défaut, rien ne quitte ce Mac.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
        .task { locales = await Transcriber.supportedLocales() }
        .sheet(item: $feedKind) { k in FeedSheet(kind: k).environmentObject(schedule) }
        .sheet(item: $pending) { p in CodeSheet(pending: p).environmentObject(library) }
    }

    // MARK: - Apparence

    private var appearance: some View {
        Card {
            Text("Apparence").font(.system(size: 15, weight: .semibold))
            HStack(spacing: 10) {
                ThemeOption(value: "light", label: "Clair", selection: $theme)
                ThemeOption(value: "dark", label: "Sombre", selection: $theme)
                ThemeOption(value: "system", label: "Comme le Mac", selection: $theme)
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
            Text("Transcription").font(.system(size: 15, weight: .semibold))
            SettingRow(title: "Langue des cours") {
                Picker("", selection: $localeID) {
                    if locales.isEmpty { Text("Français").tag("fr-FR") }
                    ForEach(locales, id: \.self) { l in
                        Text(Locale.current.localizedString(forIdentifier: l.identifier)?.capitalized ?? l.identifier).tag(l.identifier(.bcp47))
                    }
                }
                .labelsHidden().frame(width: 180)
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
                    Text("Me proposer").tag("propose")
                    Text("Faire automatiquement").tag("auto")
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
            Label("Confidentialité", systemImage: "lock").font(.system(size: 15, weight: .semibold))
            Text("La transcription et l'analyse se font toujours sur ce Mac. L'agenda et le cloud ne sont utilisés que si tu les actives.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            Text("Matières").font(.system(size: 15, weight: .semibold))
            FlowLayout(spacing: 6) {
                ForEach(library.subjects) { s in
                    Button { state.editingSubject = s } label: {
                        HStack(spacing: 7) {
                            SubjectDot(color: s.color, size: 10, square: true)
                            Text(s.name)
                        }
                    }
                    .buttonStyle(ChipButton())
                }
                Button("+ Ajouter") { state.newSubject() }.buttonStyle(ChipButton())
            }
            Text("Clique sur une matière pour changer son nom, sa couleur, son icône, son semestre et ses mots-clés.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    // MARK: - Emploi du temps

    private var calendars: some View {
        Card {
            HStack {
                Text("Emploi du temps").font(.system(size: 15, weight: .semibold))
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
                    Text("Accès refusé par macOS.").font(.system(size: 12)).foregroundStyle(.orange)
                    Button("Ouvrir les réglages") {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(u) }
                    }
                    .buttonStyle(.link).font(.system(size: 12))
                }
            }
            ForEach(ICSFeed.Kind.allCases) { kind in
                let connected = schedule.feeds.filter { $0.kind == kind }
                ForEach(connected) { f in
                    SettingRow(title: f.name, detail: f.error ?? "\(f.eventCount) créneaux · synchronisé \(f.lastSync.map { ScheduleStore.ago($0) } ?? "jamais")") {
                        Text(f.error == nil ? "Connecté" : "Erreur").font(.system(size: 12)).foregroundStyle(f.error == nil ? .green : .orange)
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
            Text("Stockage des cours").font(.system(size: 15, weight: .semibold))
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
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(library.status).font(.system(size: 12.5)) }
            } else if !library.status.isEmpty {
                Text(library.status).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            if let storageError { Text(storageError).font(.system(size: 12.5)).foregroundStyle(.red) }
            if library.needsCode { CodeCard() }
            if library.unreadable > 0 && !library.needsCode {
                Text("\(library.unreadable) cours chiffrés ne s'ouvrent pas avec le code de ce Mac.").font(.system(size: 12.5)).foregroundStyle(.orange)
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
            .font(.system(size: 10.5, weight: .semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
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
                        Capsule().fill(Color.gray.opacity(0.8)).frame(width: 34, height: 6)
                        Capsule().fill(Color.gray.opacity(0.35)).frame(width: 60, height: 6)
                        Capsule().fill(Color.gray.opacity(0.35)).frame(width: 46, height: 6)
                    }
                    .padding(8)
                }
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(selection == value ? Color.primary : Color.line, lineWidth: selection == value ? 2 : 1))
                Text(label).font(.system(size: 12.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 13.5))
                        if badge { PrivateBadge() }
                    }
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }
            .padding(8)
            .background(selected ? Color.soft : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Relier un calendrier par son adresse iCal.
struct FeedSheet: View {
    let kind: ICSFeed.Kind
    @EnvironmentObject var schedule: ScheduleStore
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var busy = false
    @State private var error: String?

    private var steps: [String] {
        switch kind {
        case .google:
            return ["Ouvre Google Agenda sur le web, puis Paramètres (roue dentée).",
                    "À gauche, clique sur ton agenda (ou celui de la fac).",
                    "Dans « Intégrer l'agenda », copie l'« Adresse secrète au format iCal ».",
                    "Colle-la ci-dessous."]
        case .outlook:
            return ["Ouvre Outlook sur le web › Paramètres › Calendrier › Calendriers partagés.",
                    "Dans « Publier un calendrier », choisis ton calendrier et « Peut afficher tous les détails », puis Publier.",
                    "Copie le lien ICS et colle-le ci-dessous."]
        case .icloud:
            return ["Le plus simple : active « Calendriers du Mac » (ton compte iCloud y est déjà).",
                    "Sinon, dans l'app Calendrier : clic droit sur le calendrier › Partager › Calendrier public.",
                    "Copie le lien (webcal://…) et colle-le ci-dessous."]
        case .other:
            return ["Sur ton ENT, Moodle, ADE ou HyperPlanning, cherche « Exporter », « Synchroniser » ou « Lien iCal / ICS ».",
                    "Copie l'adresse et colle-la ci-dessous."]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connecter \(kind.label)").font(.system(size: 18, weight: .bold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                        Text(s).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13))
                }
            }
            TextField("https://… ou webcal://…", text: $url)
                .textFieldStyle(.roundedBorder)
                .onSubmit(connect)
            Text("Le calendrier est lu directement par ce Mac ; l'adresse reste sur ce Mac. Seuls les créneaux sont utilisés, rien n'est envoyé.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.system(size: 12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton())
                Button(busy ? "Connexion…" : "Connecter", action: connect)
                    .buttonStyle(PrimaryButton())
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            do {
                _ = try await schedule.add(kind: kind, url: url)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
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
            Text(existing ? "Code de chiffrement" : "Choisis un code de chiffrement").font(.system(size: 18, weight: .bold))
            Text(existing
                 ? "Des cours chiffrés existent déjà à cet endroit. Entre le code choisi sur ton autre Mac."
                 : "Tes cours seront chiffrés sur ce Mac avant d'être envoyés : le service de stockage ne peut pas les lire. Il faudra ce même code sur tes autres Mac.")
                .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Code (8 caractères ou plus)", text: $code).textFieldStyle(.roundedBorder)
            if !existing {
                SecureField("Répète le code", text: $confirm).textFieldStyle(.roundedBorder)
                Label("Sans ce code, personne (ni toi) ne pourra relire les cours chiffrés. Note-le en lieu sûr.", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let error { Text(error).font(.system(size: 12.5)).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.buttonStyle(OutlineButton())
                Button(busy ? "Chiffrement…" : "Chiffrer et ranger", action: go)
                    .buttonStyle(PrimaryButton())
                    .disabled(busy || code.count < 8 || (!existing && code != confirm))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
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

