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

    var body: some View {
        HStack(spacing: 4) {
            if state.page != .home {
                Button { state.home() } label: {
                    Image(systemName: "house")
                }
                .buttonStyle(NavButton())
                .help("Accueil (⌘N)")
                if let prev = state.history.last, prev != .home {
                    Button { state.back() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                            Text(state.backLabel)
                        }
                    }
                    .buttonStyle(NavButton())
                    .keyboardShortcut("[", modifiers: .command)
                }
            }
            Spacer()
            if controller.isActive, state.page != .live, state.page != .home {
                Button { state.go(.live) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Color.orange).frame(width: 7, height: 7)
                        Text(runningText).lineLimit(1)
                    }
                }
                .buttonStyle(NavButton())
            }
            Button { state.go(.courses) } label: { Label("Mes cours", systemImage: "list.bullet") }
                .buttonStyle(NavButton(active: state.page == .courses))
            Button { state.go(.calendar) } label: { Label("Emploi du temps", systemImage: "calendar") }
                .buttonStyle(NavButton(active: state.page == .calendar))
            Button { state.go(.settings) } label: {
                if state.page == .settings { Label("Réglages", systemImage: "slider.horizontal.3") }
                else { Image(systemName: "slider.horizontal.3") }
            }
            .buttonStyle(NavButton(active: state.page == .settings))
            .help("Réglages")
        }
        .padding(.leading, 84)
        .padding(.trailing, 14)
        .frame(height: 52)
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
