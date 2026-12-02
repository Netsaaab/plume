import SwiftUI

/// Présentation au premier lancement : ce que fait l'app, connexion de l'emploi du temps, création des matières.
struct OnboardingView: View {
    var done: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var schedule: ScheduleStore
    @EnvironmentObject var library: LibraryStore
    @State private var step = Demo.page == "onboarding" ? 2 : 0
    @State private var feedKind: ICSFeed.Kind?
    @State private var detected: [DetectedSubject] = []
    @State private var macMessage: String?
    @State private var busy = false
    @State private var kindFolders = true

    var body: some View {
        ZStack {
            Color.page.ignoresSafeArea()
            VStack(spacing: 26) {
                HStack(spacing: 8) {
                    ForEach(0..<4) { i in
                        Capsule().fill(i <= step ? Color.primary : Color.line).frame(width: i == step ? 26 : 8, height: 8)
                    }
                }
                Group {
                    switch step {
                    case 0: welcome
                    case 1: calendar
                    case 2: subjects
                    default: ready
                    }
                }
                .frame(maxWidth: 620)
                .transition(.opacity)
            }
            .padding(40)
        }
        .animation(.easeInOut(duration: 0.2), value: step)
        .task {
            if Demo.page == "onboarding" { detected = state.detectSubjects() }
        }
    }

    // MARK: Étapes

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            Image(systemName: "waveform")
                .font(.system(size: 26, weight: .semibold))
                .frame(width: 60, height: 60)
                .background(Color.soft, in: RoundedRectangle(cornerRadius: 16))
            Text("Bienvenue dans Cours en sourdine").font(.system(size: 30, weight: .bold))
            VStack(alignment: .leading, spacing: 16) {
                point("mic.and.signal.meter", "Transcris tes cours sans le son",
                      "Fichier, micro, Zoom, Teams ou lien : le texte s'écrit pendant que tu fais autre chose.")
                point("folder", "Chaque cours est nommé et rangé",
                      "Dans la bonne matière, d'après ton emploi du temps et ce qui est dit pendant le cours.")
                point("lock", "Tout reste sur ton Mac",
                      "Transcription et analyse sans internet. Agenda et cloud seulement si tu le décides.")
            }
            HStack {
                Button("Commencer") { step = 1 }.buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction)
                Spacer()
                Button("Passer la présentation", action: done).buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.top, 6)
        }
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Relie ton emploi du temps").font(.system(size: 28, weight: .bold))
            Text("Tes matières seront créées automatiquement à partir de tes cours, et chaque transcription sera rangée toute seule.")
                .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let kind = feedKind {
                Button { feedKind = nil } label: { Label("Autres choix", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                FeedForm(kind: kind, onDone: { toSubjects() })
            } else {
                VStack(spacing: 8) {
                    option("calendar", "Calendriers du Mac", "Les comptes déjà ajoutés au Mac (iCloud, Google, Exchange…)", badge: true) {
                        busy = true
                        schedule.useMac = true
                        Task {
                            await schedule.requestMacAccess()
                            busy = false
                            if schedule.macAccess { toSubjects() }
                            else { macMessage = "macOS a refusé l'accès. Autorise « Cours en sourdine » dans Réglages Système › Confidentialité et sécurité › Calendriers, ou choisis une autre option." }
                        }
                    }
                    option("g.circle", "Google Agenda", "Avec l'adresse iCal privée de ton agenda") { feedKind = .google }
                    option("envelope", "Outlook · Microsoft 365", "Avec le lien ICS de ton calendrier") { feedKind = .outlook }
                    option("building.columns", "Emploi du temps de la fac", "Lien iCal de l'ENT, ADE, HyperPlanning, Moodle…") { feedKind = .other }
                }
                if busy { ProgressView().controlSize(.small) }
                if let macMessage { Text(macMessage).font(.system(size: 12.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                Button("Retour") { step = 0 }.buttonStyle(OutlineButton())
                Spacer()
                Button("Plus tard") { step = 3 }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
    }

    private var subjects: some View {
        VStack(alignment: .leading, spacing: 16) {
            if detected.isEmpty {
                Text("Aucune matière trouvée").font(.system(size: 28, weight: .bold))
                Text("Ton emploi du temps ne contient pas de cours sur les prochains mois. Tu pourras créer tes matières dans « Mes cours », ou plus tard depuis les réglages.")
                    .font(.system(size: 14)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Continuer") { step = 3 }.buttonStyle(PrimaryButton())
            } else {
                Text("\(detected.count) matière\(detected.count > 1 ? "s" : "") dans ton emploi du temps").font(.system(size: 28, weight: .bold))
                Text("Coche celles à créer. Tu peux changer leur nom, et leur couleur en cliquant sur la pastille.")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
                ScrollView { SubjectImportList(items: $detected) }.frame(maxHeight: 320)
                Toggle("Créer dans chaque matière un dossier par type de séance (CM, TD…)", isOn: $kindFolders)
                    .toggleStyle(.checkbox).font(.system(size: 13))
                HStack {
                    let n = detected.filter(\.selected).count
                    Button(n == 0 ? "Continuer" : "Créer \(n) matière\(n > 1 ? "s" : "")") {
                        state.createSubjects(detected, kindFolders: kindFolders)
                        step = 3
                    }
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
                    Spacer()
                    Button("Passer") { step = 3 }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("C'est prêt").font(.system(size: 30, weight: .bold))
            VStack(alignment: .leading, spacing: 14) {
                point("square.and.arrow.down", "Dépose un enregistrement",
                      "Ou choisis micro, application ou lien avec les icônes en haut de l'accueil.")
                point("sparkles", "Un nom et une matière à la fin",
                      "Quand la transcription se termine (ou que tu l'arrêtes), un clic suffit pour ranger le cours.")
                point("slider.horizontal.3", "À ton goût",
                      "Thème clair ou sombre, verrou Touch ID, matières, stockage : tout est dans les réglages.")
            }
            if !Analyzer.modelAvailable {
                Label("Pour des noms de cours plus précis, active Apple Intelligence dans Réglages Système : l'analyse se fera par l'IA d'Apple, sur ton Mac.",
                      systemImage: "lightbulb")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Button("C'est parti", action: done).buttonStyle(PrimaryButton()).keyboardShortcut(.defaultAction).padding(.top, 4)
        }
    }

    private func toSubjects() {
        detected = state.detectSubjects()
        feedKind = nil
        step = 2
    }

    private func point(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.system(size: 16)).frame(width: 34, height: 34)
                .background(Color.soft, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(text).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func option(_ icon: String, _ title: String, _ detail: String, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 36, height: 36)
                    .background(Color.soft, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 14.5, weight: .semibold))
                        if badge { PrivateBadge() }
                    }
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(RowButton())
    }
}

/// Liste à cocher des matières trouvées dans l'emploi du temps.
struct SubjectImportList: View {
    @Binding var items: [DetectedSubject]
    var body: some View {
        VStack(spacing: 4) {
            ForEach($items) { $d in
                HStack(spacing: 12) {
                    Toggle("", isOn: $d.selected).toggleStyle(.checkbox).labelsHidden()
                    Button {
                        let i = Subject.palette.firstIndex(of: d.colorHex) ?? -1
                        d.colorHex = Subject.palette[(i + 1) % Subject.palette.count]
                    } label: {
                        Circle().fill(Color(hex: d.colorHex)).frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .help("Changer la couleur")
                    TextField("Nom de la matière", text: $d.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium))
                    Text(d.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.softer, in: RoundedRectangle(cornerRadius: 10))
                .opacity(d.selected ? 1 : 0.55)
            }
        }
    }
}

/// Fenêtre « matières trouvées » (après avoir relié un calendrier, ou depuis les réglages).
struct SubjectImportSheet: View {
    @EnvironmentObject var state: AppState
    @State private var items: [DetectedSubject] = []
    @State private var kindFolders = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Matières trouvées dans ton emploi du temps").font(.system(size: 19, weight: .bold))
            Text("Coche celles à créer. Tu peux changer leur nom, et leur couleur en cliquant sur la pastille.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            ScrollView { SubjectImportList(items: $items) }.frame(maxHeight: 420)
            Toggle("Créer dans chaque matière un dossier par type de séance (CM, TD…)", isOn: $kindFolders)
                .toggleStyle(.checkbox).font(.system(size: 13))
            HStack {
                Spacer()
                Button("Annuler") { state.detected = nil }.buttonStyle(OutlineButton())
                let n = items.filter(\.selected).count
                Button("Créer \(n) matière\(n > 1 ? "s" : "")") { state.createSubjects(items, kindFolders: kindFolders) }
                    .buttonStyle(PrimaryButton())
                    .disabled(n == 0)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { items = state.detected ?? [] }
    }
}

/// Relier un calendrier par son adresse iCal (étapes, champ, vérification).
struct FeedForm: View {
    let kind: ICSFeed.Kind
    var onDone: () -> Void
    @EnvironmentObject var schedule: ScheduleStore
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
            return ["Sur ton ENT, ADE, HyperPlanning ou Moodle, cherche « Exporter », « Synchroniser » ou « Lien iCal / ICS ».",
                    "Copie l'adresse et colle-la ci-dessous."]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind.label).font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1).").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                        Text(s).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13))
                }
            }
            HStack {
                TextField("https://… ou webcal://…", text: $url)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(connect)
                Button(busy ? "Connexion…" : "Connecter", action: connect)
                    .buttonStyle(PrimaryButton())
                    .disabled(url.trimmingCharacters(in: .whitespaces).isEmpty || busy)
            }
            Text("Le calendrier est lu directement par ce Mac ; l'adresse reste sur ce Mac. Seuls les créneaux sont utilisés, rien n'est envoyé.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.system(size: 12.5)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func connect() {
        busy = true
        error = nil
        Task {
            do {
                _ = try await schedule.add(kind: kind, url: url)
                onDone()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
