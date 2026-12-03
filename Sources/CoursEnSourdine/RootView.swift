import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage("onboarded2") private var onboarded = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.page)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) { NoticeBanner() }
        .overlay { if state.locked { LockView() } }
        .sheet(isPresented: Binding(get: { state.finishSheet && state.finishedID != nil },
                                    set: { if !$0 { state.finishSheet = false; state.finishedID = nil } })) {
            if let id = state.finishedID {
                FinishedCard(id: id)
                    .padding(22)
                    .frame(width: 660)
                    .environmentObject(state).environmentObject(library).environmentObject(controller)
            }
        }
        .sheet(isPresented: Binding(get: { state.detected != nil }, set: { if !$0 { state.detected = nil } })) {
            SubjectImportSheet()
                .environmentObject(state).environmentObject(library)
        }
        .overlay {
            if !onboarded && !Demo.isOn || Demo.page == "onboarding" {
                OnboardingView(done: { onboarded = true })
            }
        }
        .sheet(item: $state.rewriteTarget) { t in
            RewriteSheet(target: t).environmentObject(state)
        }
        .sheet(item: $state.editingSubject) { s in
            SubjectEditor(subject: s).environmentObject(library).environmentObject(state)
        }
        .onAppear { AppState.applyTheme(theme) }
        .onChange(of: theme) { _, v in AppState.applyTheme(v) }
        .onChange(of: controller.phase) { _, phase in
            // une écoute en direct démarre : on montre le texte au fil de l'eau
            if case .preparing = phase, let s = controller.session, s.source == .app || s.source == .mic {
                state.go(.live)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state.page {
        case .home: HomeView()
        case .courses: CoursesView()
        case .calendar: CalendarView()
        case .settings: SettingsView()
        case .browser: BrowserView()
        case .live: LiveView()
        case .course(let id): CourseView(id: id).id(id)
        }
    }
}

struct TopBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController

    /// Onglet allumé selon la page.
    private var tab: Page? {
        switch state.page {
        case .home, .live, .browser: return .home
        case .courses, .course: return .courses
        case .calendar: return .calendar
        case .settings: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // bande des boutons de la fenêtre (fermer, réduire, agrandir), dans la couleur des fenêtres macOS :
            // gris clair en thème clair, gris moyen en thème sombre, différente du fond de la page
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
                .frame(height: 32)
            bar
        }
    }

    private var bar: some View {
        ZStack {
            HStack(spacing: 8) {
                // retour, bien séparé des boutons de la fenêtre
                Button { state.back() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                        if !state.history.isEmpty { Text(state.backLabel).lineLimit(1) }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.soft, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(state.history.isEmpty ? Color.secondary.opacity(0.5) : Color.primary.opacity(0.85))
                .disabled(state.history.isEmpty)
                .keyboardShortcut("[", modifiers: .command)
                .help("Précédent (⌘[)")
                Spacer()
                if let r = state.rewriteStatus {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(r).lineLimit(1)
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 240, alignment: .trailing)
                }
                if controller.isActive, state.page != .live, state.page != .home {
                    Button { state.go(.live) } label: {
                        HStack(spacing: 6) {
                            Circle().fill(Color.orange).frame(width: 7, height: 7)
                            Text(runningText).lineLimit(1)
                        }
                    }
                    .buttonStyle(NavButton())
                }
                Button { state.go(.settings) } label: { Image(systemName: "gearshape") }
                    .buttonStyle(NavButton(active: state.page == .settings))
                    .help("Réglages (⌘,)")
            }
            // onglets au centre de la barre
            HStack(spacing: 2) {
                tabButton("Mes cours", "list.bullet", .courses)
                tabButton("Accueil", "house", .home)
                tabButton("Emploi du temps", "calendar", .calendar)
            }
            .padding(3)
            .background(Color.soft, in: Capsule())
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    private func tabButton(_ title: String, _ icon: String, _ page: Page) -> some View {
        let on = tab == page
        return Button {
            if page == .home { state.home() } else { state.go(page) }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 13, weight: on ? .semibold : .medium))
                .padding(.horizontal, 12)
                .frame(height: 28)
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .background(on ? Color.page : Color.clear, in: Capsule())
                .shadow(color: on ? .black.opacity(0.12) : .clear, radius: 1.5, y: 1)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var runningText: String {
        if let p = controller.progress { return "Transcription · \(Int(p * 100)) %" }
        return "Transcription en cours"
    }
}

struct NoticeBanner: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        if let n = state.notice {
            HStack(spacing: 10) {
                Text(n).font(.system(size: 13))
                Button { state.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.line))
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: n) {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if state.notice == n { withAnimation { state.notice = nil } }
            }
        }
    }
}

struct LockView: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "lock.fill").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("Cours en sourdine est verrouillée").font(.system(size: 18, weight: .semibold))
                Button("Déverrouiller") { state.unlock() }
                    .buttonStyle(PrimaryButton())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { state.unlock() }
    }
}
