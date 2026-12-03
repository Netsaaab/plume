import SwiftUI

/// Onglet « Réviser » d'un cours : fiches de révision et quiz.
struct StudyPanel: View {
    let session: Session
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var selected: UUID?
    @State private var confirmDelete = false

    private var current: StudySet? {
        session.study.first { $0.id == selected } ?? session.study.last
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if session.study.count > 1 {
                    Menu {
                        ForEach(session.study.reversed()) { s in Button(s.label) { selected = s.id } }
                    } label: { Text(current?.label ?? "Série") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .padding(.horizontal, 10).frame(height: 28)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                } else if let c = current {
                    Text(c.label).uiFont(12.5).foregroundStyle(.secondary)
                }
                if state.rewritingIDs.contains(session.id), let st = state.rewriteStatus {
                    ProgressView().controlSize(.small)
                    Text(st).uiFont(12.5).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { state.askRewrite([session.id], label: session.title) } label: {
                    Label("Nouvelle série", systemImage: "plus")
                }
                .buttonStyle(OutlineButton(compact: true))
                if current != nil { DeleteIcon { confirmDelete = true } }
            }
            .uiMaxWidth(820)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            Divider()
            ScrollView {
                Group {
                    if let c = current {
                        if c.kind == .cards {
                            CardsRunner(deck: c) { save($0) }.id(c.id)
                        } else {
                            QuizRunner(deck: c) { save($0) }.id(c.id)
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "rectangle.on.rectangle.angled").uiFont(26).foregroundStyle(.secondary)
                            Text(state.rewritingIDs.contains(session.id) ? "Préparation en cours…" : "Pas encore de fiches ni de quiz pour ce cours.")
                                .uiFont(15, weight: .semibold)
                            Text("Une IA prépare des fiches question-réponse ou un quiz à partir du cours.")
                                .foregroundStyle(.secondary)
                            Button("Préparer des fiches ou un quiz…") { state.askRewrite([session.id], label: session.title) }
                                .buttonStyle(PrimaryButton())
                                .padding(.top, 6)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    }
                }
                .uiMaxWidth(760)
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { if Demo.page == "cards" { selected = session.study.first?.id } }
        .confirmationDialog("Supprimer cette série ?", isPresented: $confirmDelete) {
            Button("Supprimer", role: .destructive) {
                guard let c = current, var s = library.session(session.id) else { return }
                s.study.removeAll { $0.id == c.id }
                library.save(s)
                selected = nil
            }
        } message: {
            Text("La transcription du cours n'est pas touchée.")
        }
    }

    private func save(_ set: StudySet) {
        guard var s = library.session(session.id), let i = s.study.firstIndex(where: { $0.id == set.id }) else { return }
        s.study[i] = set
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
                ProgressView(value: Double(known), total: Double(max(1, deck.cards.count))).frame(width: 160)
                Spacer()
                Toggle("Seulement celles à revoir", isOn: $onlyMissed)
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
                        Text(flipped ? "RÉPONSE" : "QUESTION")
                            .uiFont(11, weight: .bold).tracking(1.2).foregroundStyle(.secondary)
                        Text(flipped ? card.back : card.front)
                            .uiFont(flipped ? 17 : 21, weight: flipped ? .regular : .semibold)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if !flipped {
                            Text("Clique pour voir la réponse").uiFont(12).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .background(flipped ? Color.soft : Color.page, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.line))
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
                .padding(.top, 6)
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
                                .frame(width: 22, height: 22).background(Color.soft, in: Circle())
                            Text(choice).uiFont(14.5).fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            if picked != nil && i == q.answer { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                            if picked == i && i != q.answer { Image(systemName: "xmark.circle.fill").foregroundStyle(.red) }
                        }
                        .padding(12)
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
