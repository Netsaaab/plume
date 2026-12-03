import SwiftUI

/// Onglet « Réviser » d'un cours : les fiches à gauche, le quiz à droite (l'un sous l'autre si la fenêtre est étroite).
struct StudyPanel: View {
    let session: Session
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var cardsID: UUID?
    @State private var quizID: UUID?
    @State private var toDelete: StudySet?

    private func sets(_ k: StudyKind) -> [StudySet] { session.study.filter { $0.kind == k } }
    private func current(_ k: StudyKind) -> StudySet? {
        let list = sets(k)
        let sel = k == .cards ? cardsID : quizID
        return list.first { $0.id == sel } ?? list.last
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if state.rewritingIDs.contains(session.id), let st = state.rewriteStatus {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(st).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 28) {
                        column(.cards).frame(minWidth: 380)
                        column(.quiz).frame(minWidth: 380)
                    }
                    VStack(alignment: .leading, spacing: 34) {
                        column(.cards)
                        column(.quiz)
                    }
                }
            }
            .uiMaxWidth(1040)
            .uiPadding(.horizontal, 24)
            .uiPadding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .onAppear { if Demo.page == "cards" { quizID = nil } }
        .confirmationDialog("Supprimer cette série ?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })) {
            Button("Supprimer", role: .destructive) {
                guard let d = toDelete, var s = library.session(session.id) else { return }
                s.study.removeAll { $0.id == d.id }
                library.save(s)
                toDelete = nil
            }
        } message: {
            Text("La transcription du cours n'est pas touchée.")
        }
    }

    private func ask(_ k: StudyKind) {
        UserDefaults.standard.set(k.rawValue, forKey: "ai.lastChoice")
        state.askRewrite([session.id], label: session.title)
    }

    @ViewBuilder private func column(_ k: StudyKind) -> some View {
        let list = sets(k)
        let cur = current(k)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(k == .cards ? "Fiches" : "Quiz").uiFont(15, weight: .bold)
                if list.count > 1 {
                    Menu {
                        ForEach(list.reversed()) { s in
                            Button(s.label) { if k == .cards { cardsID = s.id } else { quizID = s.id } }
                        }
                    } label: { Text(cur.map { "\($0.provider) · \(Fmt.dayShort.string(from: $0.created))" } ?? "Série") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .uiFont(12.5)
                } else if let c = cur {
                    Text("· \(c.provider)").uiFont(12.5).foregroundStyle(.secondary)
                }
                Spacer()
                if let c = cur {
                    Button { ask(k) } label: {
                        Label { Text("Nouvelle série") } icon: { Image(systemName: "sparkles").foregroundStyle(.purple) }
                    }
                    .buttonStyle(OutlineButton(compact: true))
                    DeleteIcon { toDelete = c }
                }
            }
            if let c = cur {
                if k == .cards {
                    CardsRunner(deck: c) { save($0) }.id(c.id)
                } else {
                    QuizRunner(deck: c) { save($0) }.id(c.id)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: k.icon).uiFont(24).foregroundStyle(.secondary)
                    Text(k == .cards ? "Pas encore de fiches pour ce cours." : "Pas encore de quiz pour ce cours.")
                        .uiFont(14, weight: .semibold)
                    Text(k.subtitle).uiFont(12.5).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button { ask(k) } label: {
                        Label { Text(k == .cards ? "Préparer des fiches" : "Préparer un quiz") } icon: { Image(systemName: "sparkles") }
                    }
                    .buttonStyle(PrimaryButton())
                    .uiPadding(.top, 4)
                }
                .uiPadding(24)
                .frame(maxWidth: .infinity, minHeight: 260)
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4])).foregroundStyle(Color.line))
            }
        }
    }

    private func save(_ deck: StudySet) {
        guard var s = library.session(session.id), let i = s.study.firstIndex(where: { $0.id == deck.id }) else { return }
        s.study[i] = deck
        library.save(s)
    }
}

/// Fiches : clic (ou espace) pour retourner, puis « Je savais » / « À revoir ».
struct CardsRunner: View {
    @State var deck: StudySet
    let onChange: (StudySet) -> Void
    @State private var index = 0
    @State private var flipped = false
    @State private var onlyMissed = false

    private var order: [Int] {
        deck.cards.indices.filter { !onlyMissed || deck.cards[$0].known != true }
    }

    var body: some View {
        let list = order
        let known = deck.cards.filter { $0.known == true }.count
        VStack(spacing: 18) {
            HStack {
                Text("\(known) sue\(known > 1 ? "s" : "") sur \(deck.cards.count)").uiFont(13).foregroundStyle(.secondary)
                ProgressView(value: Double(known), total: Double(max(1, deck.cards.count)))
                    .tint(.green)
                    .frame(maxWidth: 160)
                Spacer(minLength: 8)
                Toggle("À revoir seulement", isOn: $onlyMissed)
                    .toggleStyle(.checkbox).uiFont(12.5)
                    .onChange(of: onlyMissed) { _, _ in index = 0; flipped = false }
            }
            if list.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.seal").uiFont(30).foregroundStyle(.green)
                    Text("Tout est su !").uiFont(16, weight: .semibold)
                    Button("Tout reprendre") {
                        for i in deck.cards.indices { deck.cards[i].known = nil }
                        onlyMissed = false
                        index = 0
                        onChange(deck)
                    }
                    .buttonStyle(OutlineButton(compact: true))
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                let i = list[min(index, list.count - 1)]
                let card = deck.cards[i]
                Button { withAnimation(.easeInOut(duration: 0.25)) { flipped.toggle() } } label: {
                    VStack(spacing: 14) {
                        Text((flipped ? "RÉPONSE" : "QUESTION") + " · \(min(index, list.count - 1) + 1) / \(list.count)")
                            .uiFont(11, weight: .bold).tracking(1.2).foregroundStyle(.secondary)
                        Text(flipped ? card.back : card.front)
                            .uiFont(flipped ? 17 : 21, weight: flipped ? .regular : .semibold)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if !flipped {
                            Text("Clic ou espace pour retourner la fiche").uiFont(12).foregroundStyle(.tertiary)
                        }
                    }
                    .uiPadding(28)
                    .frame(maxWidth: .infinity, minHeight: 250)
                    .background(flipped ? Color.soft : Color.page, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
                    .background(alignment: .bottomTrailing) {
                        // la pile de fiches derrière
                        ZStack {
                            RoundedRectangle(cornerRadius: 18).fill(Color.soft).overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
                                .offset(x: 10, y: 10)
                            RoundedRectangle(cornerRadius: 18).fill(Color.softer).overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
                                .offset(x: 5, y: 5)
                        }
                    }
                    .shadow(color: .black.opacity(0.05), radius: 10, y: 4)
                    .uiPadding(.trailing, 10).uiPadding(.bottom, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])
                HStack(spacing: 10) {
                    Button { move(-1, list.count) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(OutlineButton(compact: true))
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Text("\(min(index, list.count - 1) + 1) / \(list.count)").uiFont(13).monospacedDigit().foregroundStyle(.secondary)
                    Button { move(1, list.count) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(OutlineButton(compact: true))
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    Spacer()
                    Button { mark(i, false, list.count) } label: { Label("À revoir", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(OutlineButton())
                    Button { mark(i, true, list.count) } label: { Label("Je savais", systemImage: "checkmark") }
                        .buttonStyle(PrimaryButton())
                }
            }
        }
    }

    private func move(_ d: Int, _ n: Int) {
        flipped = false
        index = (index + d + n) % max(1, n)
    }

    private func mark(_ i: Int, _ ok: Bool, _ n: Int) {
        deck.cards[i].known = ok
        onChange(deck)
        flipped = false
        if onlyMissed && ok {
            index = min(index, max(0, n - 2))
        } else {
            index = (index + 1) % max(1, n)
        }
    }
}

/// Quiz : une question à la fois, correction immédiate, score à la fin.
struct QuizRunner: View {
    @State var deck: StudySet
    let onChange: (StudySet) -> Void
    @State private var index = 0
    @State private var picked: Int?
    @State private var score = 0
    @State private var finished = false

    var body: some View {
        if finished {
            VStack(spacing: 12) {
                Text("\(score) / \(deck.quiz.count)").uiFont(40, weight: .bold).monospacedDigit()
                Text(score == deck.quiz.count ? "Sans faute !" : score * 2 >= deck.quiz.count ? "Bien joué." : "Encore un tour pour bien le retenir.")
                    .uiFont(15).foregroundStyle(.secondary)
                if let best = deck.bestScore { Text("Meilleur score : \(best) / \(deck.quiz.count)").uiFont(12.5).foregroundStyle(.secondary) }
                Button("Recommencer") {
                    index = 0; picked = nil; score = 0; finished = false
                }
                .buttonStyle(PrimaryButton())
                .uiPadding(.top, 6)
            }
            .frame(maxWidth: .infinity, minHeight: 300)
        } else if deck.quiz.indices.contains(index) {
            let q = deck.quiz[index]
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Question \(index + 1) sur \(deck.quiz.count)").uiFont(12.5).foregroundStyle(.secondary)
                    Spacer()
                    Text("Score : \(score)").uiFont(12.5).monospacedDigit().foregroundStyle(.secondary)
                }
                ProgressView(value: Double(index), total: Double(deck.quiz.count))
                Text(q.question).uiFont(19, weight: .semibold).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(q.choices.enumerated()), id: \.offset) { i, choice in
                    Button { answer(i, q) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(String(UnicodeScalar(65 + i)!)).uiFont(12, weight: .bold)
                                .uiFrame(width: 22, height: 22).background(Color.soft, in: Circle())
                            Text(choice).uiFont(14.5).fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            if picked != nil && i == q.answer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            if picked == i && i != q.answer { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                        }
                        .uiPadding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(fill(i, q), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.line))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(picked != nil)
                }
                if picked != nil {
                    if !q.explanation.isEmpty {
                        Text(q.explanation).uiFont(13.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Spacer()
                        Button(index + 1 < deck.quiz.count ? "Question suivante" : "Voir le score") { next() }
                            .buttonStyle(PrimaryButton())
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
    }

    private func fill(_ i: Int, _ q: QuizQuestion) -> Color {
        guard let p = picked else { return Color.page }
        if i == q.answer { return Color.green.opacity(0.12) }
        if i == p { return Color.red.opacity(0.10) }
        return Color.page
    }

    private func answer(_ i: Int, _ q: QuizQuestion) {
        picked = i
        if i == q.answer { score += 1 }
    }

    private func next() {
        picked = nil
        if index + 1 < deck.quiz.count {
            index += 1
        } else {
            finished = true
            if score > (deck.bestScore ?? -1) {
                deck.bestScore = score
                onChange(deck)
            }
        }
    }
}
