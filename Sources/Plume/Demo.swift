import Foundation

/// Mode démonstration, utilisé seulement par les tests de fabrication (variable d'environnement COURS_DEMO) :
/// une bibliothèque d'exemple dans un dossier temporaire, pour vérifier les écrans remplis.
@MainActor
enum Demo {
    nonisolated static var page: String? { ProcessInfo.processInfo.environment["COURS_DEMO"] }
    nonisolated static var isOn: Bool { page != nil }
    static func seed(_ state: AppState) {
        let lib = state.library
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let monday = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        func at(_ day: Int, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(byAdding: .minute, value: (day * 24 + h) * 60 + m, to: monday) ?? Date()
        }
        // emploi du temps de la semaine
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyyMMdd'T'HHmmss"
        func ev(_ uid: String, _ title: String, _ d: Int, _ h: Int, _ m: Int, _ dur: Int, _ loc: String) -> String {
            "BEGIN:VEVENT\nUID:\(uid)\nDTSTART:\(f.string(from: at(d, h, m)))\nDTEND:\(f.string(from: at(d, h, m + dur)))\nSUMMARY:\(title)\nLOCATION:\(loc)\nEND:VEVENT\n"
        }
        let ics = "BEGIN:VCALENDAR\n"
            + ev("1", "CM - DROIT DES SOCIETES - L3 Droit", 0, 9, 0, 170, "Amphi B")
            + ev("2", "Anglais juridique", 0, 14, 0, 120, "Salle 4")
            + ev("3", "Histoire du droit (CM) - M. Durand", 1, 14, 0, 115, "Amphi A")
            + ev("4", "CM Droit des sociétés", 2, 9, 0, 178, "Amphi B")
            + ev("5", "DROIT FISCAL - UE5", 2, 14, 0, 100, "Salle 12")
            + ev("6", "TD Droit des sociétés gr. 3", 3, 8, 30, 90, "Salle 8")
            + ev("7", "TD Histoire du droit gr. 3", 3, 13, 0, 110, "Salle 12")
            + ev("8", "Anglais juridique", 4, 9, 0, 120, "Salle 4")
            + "END:VCALENDAR\n"
        state.schedule.loadDemo(ics)
        if page == "onboarding" { return }
        var soc = lib.addSubject(name: "Droit des sociétés", semester: "S1")
        soc.icon = "building.columns"
        soc.keywords = ["DSoc"]
        lib.saveSubject(soc)
        let socCM = lib.addFolder(name: "CM", parent: soc.id)
        let socTD = lib.addFolder(name: "TD", parent: soc.id)
        lib.addFolder(name: "Fiches de révision", parent: soc.id)
        var hist = lib.addSubject(name: "Histoire du droit", semester: "S1")
        hist.icon = "book.closed"
        lib.saveSubject(hist)
        var fisc = lib.addSubject(name: "Droit fiscal", semester: "S1")
        fisc.icon = "eurosign.circle"
        lib.saveSubject(fisc)
        var ang = lib.addSubject(name: "Anglais juridique", semester: "S1")
        ang.icon = "text.bubble"
        lib.saveSubject(ang)


        let lines = [
            "On arrive maintenant aux conventions réglementées. Toute convention entre la société et l'un de ses dirigeants doit être autorisée au préalable par le conseil d'administration.",
            "Attention, l'intéressé ne prend pas part au vote. Et si l'autorisation manque, la convention peut être annulée, mais seulement si elle a eu des conséquences dommageables pour la société.",
            "L'action en nullité se prescrit par trois ans à compter de la convention, ou de sa révélation si elle a été dissimulée.",
            "Troisième catégorie : les conventions libres, c'est-à-dire les opérations courantes conclues à des conditions normales. Elles échappent à toute procédure.",
            "Le commissaire aux comptes présente un rapport spécial à l'assemblée générale, qui statue sur les conventions réglementées.",
            "Retenez bien la différence entre conventions réglementées, conventions libres et conventions interdites.",
        ]
        func course(_ title: String, _ subj: Subject?, _ kind: String, _ when: Date, _ dur: Double, read: Double = 0) -> Session {
            var s = Session(title: title, source: .browser, sourceName: "téléchargement", speed: 0)
            s.subjectID = subj?.id
            s.kind = kind
            s.recordedAt = when
            s.created = when.addingTimeInterval(dur + 600)
            s.duration = dur
            s.lastPosition = read
            s.segments = lines.enumerated().map { i, t in
                Segment(start: Double(i) * 45 + 2452, end: Double(i) * 45 + 2490, text: t, mediaTime: Double(i) * 45 + 2452)
            }
            return s
        }
        lib.save(course("Séance 6 · Le conseil d'administration", socCM, "CM", at(-5, 9), 10260, read: 10260))
        var s7 = course("Séance 7 · Les conventions réglementées", socCM, "CM", at(2, 9), 10684, read: 2497)
        s7.rewrites = [Rewrite(style: .structured, prompt: nil, provider: "Claude", model: "claude-sonnet-5-5", text: """
        # Les conventions réglementées

        ## I. Le principe : l'autorisation préalable

        Toute **convention réglementée**, c'est-à-dire conclue entre la société et l'un de ses dirigeants (ou un actionnaire important), doit être **autorisée au préalable par le conseil d'administration**.

        - L'intéressé **ne prend pas part au vote**.
        - Le conseil doit **motiver** son autorisation.

        ## II. La sanction : la nullité

        ### A. Une nullité facultative

        À défaut d'autorisation, la convention **peut être annulée**, mais seulement si elle a eu des **conséquences dommageables** pour la société.

        ### B. La prescription

        L'action en nullité se prescrit par **trois ans** à compter de la convention, ou de sa **révélation** si elle a été dissimulée.

        ## III. Les autres catégories

        1. **Conventions libres** : opérations courantes conclues à des conditions normales, sans procédure.
        2. **Conventions interdites** : prêts, découverts, cautions au profit des dirigeants personnes physiques.

        > À retenir : autorisation préalable, vote sans l'intéressé, rapport spécial du commissaire aux comptes, approbation par l'assemblée.
        """)]
        // de quoi réviser : un paquet de cartes (dont certaines à revoir) et un quiz avec des erreurs
        var due = Flashcard(front: "Qui autorise une convention réglementée ?", back: "Le conseil d'administration, avant sa conclusion.")
        due.due = Date().addingTimeInterval(-3600)
        var later = Flashcard(front: "Délai de prescription de l'action en nullité ?", back: "Trois ans, à compter de la convention ou de sa révélation.")
        later.due = Date().addingTimeInterval(86400 * 3); later.interval = 3; later.reviews = 1
        s7.decks = [Deck(provider: "Claude", cards: [due, later,
                                                     Flashcard(front: "Conventions libres ?", back: "Opérations courantes conclues à des conditions normales.")])]
        var q1 = QuizQuestion(kind: .vf, question: "Le dirigeant intéressé prend part au vote.")
        q1.options = ["Vrai", "Faux"]; q1.correct = [1]
        var q2 = QuizQuestion(kind: .qcm, question: "Qui établit le rapport spécial ?")
        q2.options = ["Le commissaire aux comptes", "Le président", "L'assemblée"]; q2.correct = [0]
        var quiz = Quiz(provider: "Claude", questions: [q1, q2])
        quiz.best = 1; quiz.mistakes = [q2.id]
        s7.quizzes = [quiz]
        lib.save(s7)
        lib.save(course("TD 3 · Abus de majorité", socTD, "TD", at(-6, 8, 30), 5400))
        lib.save(course("L'Ancien Régime", hist, "CM", at(1, 14), 6900, read: 6900))
        lib.save(course("La TVA", fisc, "CM", at(2, 14), 6000))
        lib.save(course("Contracts and torts", ang, "CM", at(0, 14), 7200, read: 7200))
        lib.save(course("Torts, part 2", ang, "CM", at(-3, 14), 7100))
        // un cours qui vient d'être transcrit, avec sa proposition
        var fresh = course("enregistrement-03-12", nil, "TD", at(3, 13), 6600)
        fresh.needsFiling = true
        fresh.suggestion = Suggestion(
            title: "TD 4 · Les coutumes", subjectID: hist.id, newSubjectName: nil, kind: "TD",
            reasons: [.init(icon: "calendar", text: "Enregistré pendant le créneau « TD Histoire du droit gr. 3 » de ton emploi du temps (\(Fmt.dayLong.string(from: at(3, 13))), 13 h – 14 h 50)"),
                      .init(icon: "arrow.turn.down.right", text: "Fait suite à « L'Ancien Régime » (\(Fmt.dayShort.string(from: at(1, 14))))"),
                      .init(icon: "list.bullet", text: "Thèmes abordés : coutumes, droit coutumier, rédaction des coutumes, ordonnances royales")],
            themes: ["coutumes", "droit coutumier"], eventID: nil, byModel: true)
        lib.save(fresh)
        state.finishedID = fresh.id

        // documents importés (PDF, Word) : dans la matière et à ranger
        if page == "documents" || page == "document" {
            let polys = lib.addFolder(name: "Polycopiés", parent: soc.id)
            func doc(_ title: String, _ file: String, _ pages: Int, _ folder: UUID?, _ blocks: [(Int, String)], daysAgo: Double, updated: Bool = false) -> Session {
                var s = Session(title: title, source: .file, sourceName: file)
                s.created = Date().addingTimeInterval(-daysAgo * 86400)
                s.subjectID = folder
                s.needsFiling = folder == nil
                var d = ImportedDoc(fileName: file, ext: (file as NSString).pathExtension.lowercased())
                d.pages = pages
                d.path = "/Users/demo/Downloads/" + file
                if updated { d.updated = Date() }
                s.document = d
                s.setDocumentText(blocks.map { DocBlock(level: $0.0, text: $0.1) })
                return s
            }
            let polyText: [(Int, String)] = [
                (1, "I. La constitution de la société"),
                (2, "A. Le contrat de société"),
                (0, "La société est instituée par deux ou plusieurs personnes qui conviennent par un contrat d'affecter à une entreprise commune des biens ou leur industrie, en vue de partager le bénéfice ou de profiter de l'économie qui pourra en résulter (art. 1832 C. civ.)."),
                (0, "Trois éléments la caractérisent : les apports, la participation aux résultats et l'affectio societatis, c'est-à-dire la volonté de collaborer sur un pied d'égalité."),
                (2, "B. L'immatriculation"),
                (0, "La société jouit de la personnalité morale à compter de son immatriculation au registre du commerce et des sociétés. Avant cette date, les actes accomplis au nom de la société en formation engagent ceux qui les ont passés."),
                (1, "II. Le fonctionnement de la société"),
                (2, "A. Les dirigeants"),
                (0, "Les dirigeants représentent la société à l'égard des tiers. Les clauses statutaires qui limitent leurs pouvoirs sont inopposables aux tiers."),
                (3, "1. La nomination"),
                (0, "Dans la société anonyme, le directeur général est nommé par le conseil d'administration, qui fixe sa rémunération et peut le révoquer à tout moment."),
            ]
            let poly = doc("Polycopié · Droit des sociétés", "Poly_droit_des_societes.pdf", 48, polys.id, polyText, daysAgo: 11, updated: true)
            lib.save(poly)
            lib.save(doc("Plan du cours", "Plan_DSoc.docx", 3, polys.id, [(1, "Plan du cours"), (0, "I. La constitution · II. Le fonctionnement · III. La dissolution")], daysAgo: 25))
            lib.save(doc("Poly_droit_des_contrats", "Poly_droit_des_contrats.pdf", 31, nil, polyText, daysAgo: 0))
            lib.save(doc("Fiche_methodo_commentaire", "Fiche_methodo_commentaire.docx", 4, nil, polyText, daysAgo: 1))
            UserDefaults.standard.set(true, forKey: "courses.toFileOpen")
            UserDefaults.standard.set("", forKey: "courses.open")
            UserDefaults.standard.set(false, forKey: "doc.pages")
            if page == "document" { state.page = .course(poly.id); return }
        }

        apply(state)
    }

    private static func apply(_ state: AppState) {
        switch page {
        case "courses", "subject", "documents": state.page = .courses
        case "calendar": state.page = .calendar
        case "revise", "create": state.page = .revise
        case "settings": state.page = .settings
        case "sheet":
            state.page = .courses
            state.finishSheet = true
        case "rewrite", "rewrite-sheet", "polish":
            if let s = state.library.sessions.first(where: { $0.title.hasPrefix("Séance 7") }) {
                state.courseTabRequest = 1
                state.page = .course(s.id)
            }
        case "busy":
            state.page = .calendar
            state.demoBusy()
        case "kinds": state.page = .courses
        case "ai", "menu-folder", "menu-course":
            state.page = page == "ai" ? .settings : .courses
        case "revision-settings": state.openSettings(.revision)
        case "course":
            if let s = state.library.sessions.first(where: { $0.title.hasPrefix("Séance 7") }) { state.page = .course(s.id) }
        default: state.page = .home
        }
    }
}
