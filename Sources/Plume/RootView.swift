import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage("onboarded2") private var onboarded = false

    @AppStorage(Pref.uiScale) private var scalePref = "auto"
    @State private var windowSize = CGSize(width: 1180, height: 780)

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            content
                .id(state.page)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { windowSize = geo.size }
                .onChange(of: geo.size) { _, s in windowSize = s }
        })
        .background(Color.page)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) { NoticeBanner() }
        .overlay(alignment: .bottomTrailing) { UpdateBanner() }
        .overlay(alignment: .topTrailing) { quickPanel }
        .sheet(isPresented: Binding(get: { state.finishSheet && state.finishedID != nil },
                                    set: { if !$0 { state.finishSheet = false; state.finishedID = nil } })) {
            if let id = state.finishedID {
                FinishedCard(id: id)
                    .environment(\.bareCard, true)
                    .uiFrame(width: 640)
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
        .font(.system(size: 13 * scale))
        .controlSize(scale >= 1.2 ? .large : .regular)
        .environment(\.uiScale, scale)
    }

    private var scale: CGFloat { UIScale.value(for: windowSize, pref: scalePref) }

    /// Menu rapide des réglages : un panneau dans la fenêtre, sous la roue ; un clic à côté le ferme.
    @ViewBuilder private var quickPanel: some View {
        if state.quickSettings {
            let close = { withAnimation(.easeOut(duration: 0.14)) { state.quickSettings = false } }
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                QuickSettings(close: close)
                    .environmentObject(state.updater)
                    .background(Color.page, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
                    .padding(.top, 30)
                    .padding(.trailing, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)))
                Button("", action: close).keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state.page {
        case .home: HomeView()
        case .courses: CoursesView()
        case .calendar: CalendarView()
        case .revise: ReviseView()
        case .settings: SettingsView()
        case .browser: BrowserView()
        case .live: LiveView()
        case .course(let id): CourseView(id: id).id(id)
        case .archive(let label): ArchiveView(label: label).id(label)
        case .binder(let s, let k): BinderView(subject: s, kind: k).id("\(s)\(k)")
        case .ai(let p):
            AIWindowView(payload: p)
                .uiPadding(.horizontal, 24)
                .uiPadding(.top, 8)
                .uiPadding(.bottom, 20)
        }
    }
}

struct TopBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController
    @Environment(\.uiScale) private var scale
    @Namespace private var tabSpace

    /// Onglet allumé selon la page.
    private var tab: Page? {
        switch state.page {
        case .home, .live, .browser: return .home
        case .courses, .course, .archive, .ai, .binder: return .courses
        case .calendar: return .calendar
        case .revise: return .revise
        case .settings: return nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // bande des boutons de la fenêtre (fermer, réduire, agrandir), dans la couleur des fenêtres macOS :
            // gris clair en thème clair, gris moyen en thème sombre, différente du fond de la page
            // place des boutons de la fenêtre (fermer, réduire, agrandir), sans bandeau de couleur :
            // la barre des onglets garde sa position, en fenêtre comme en plein écran
            // la ligne des boutons de la fenêtre : précédent et suivant juste après eux, réglages tout à droite,
            // à la même taille qu'eux (comme dans le Finder)
            ZStack {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { Self.titleDoubleClick() }
                HStack(spacing: 2) {
                    Color.clear.frame(width: 74, height: 1)
                    navIcon("chevron.left", enabled: state.canGoBack) { withAnimation(.easeInOut(duration: 0.2)) { state.back() } }
                        .keyboardShortcut("[", modifiers: .command)
                        .help(state.history.isEmpty ? "Précédent (⌘[ ou deux doigts vers la droite)" : "Retour à « \(state.backLabel) » (⌘[ ou deux doigts vers la droite)")
                    navIcon("chevron.right", enabled: !state.forwardStack.isEmpty) { withAnimation(.easeInOut(duration: 0.2)) { state.forward() } }
                        .keyboardShortcut("]", modifiers: .command)
                        .help(state.forwardStack.isEmpty ? "Suivant (⌘])" : "Aller à « \(state.forwardLabel) » (⌘])")
                    Spacer()
                    navIcon("gearshape") { withAnimation(.easeOut(duration: 0.16)) { state.quickSettings.toggle() } }
                        .help("Réglages")
                }
                .padding(.trailing, 10)
            }
            .frame(height: 30)
            .onAppear {
                if Demo.page == "quick" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { state.quickSettings = true } }
            }
            bar
        }
    }

    /// Double-clic en haut de la fenêtre : comme dans les autres apps du Mac (remplir l'écran, ou ce que
    /// Réglages Système › Bureau et Dock demande).
    static func titleDoubleClick() {
        guard let w = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": w.miniaturize(nil)
        case "None": break
        default: w.zoom(nil)
        }
    }

    /// Largeur de la barre : sur une fenêtre étroite, les tâches en cours ne montrent qu'une icône animée.
    @State private var barWidth: CGFloat = 1200

    /// Place libre de chaque côté des onglets centrés.
    private var sideRoom: CGFloat { barWidth / 2 - 280 * scale }

    /// Précédent, suivant et réglages : de simples icônes à la taille des boutons de la fenêtre,
    /// toutes de la même couleur, qui s'allument au survol.
    private func navIcon(_ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button { if enabled { action() } } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.6))
                .frame(width: 26, height: 22)
                .hoverFill(RoundedRectangle(cornerRadius: 6), enabled ? 0.09 : 0)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private var bar: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { Self.titleDoubleClick() }
            HStack(spacing: 8) {
                Spacer()
                tasks
            }
            // onglets au centre de la barre
            HStack(spacing: 2) {
                tabButton("Réviser", "rectangle.on.rectangle.angled", .revise)
                tabButton("Mes cours", "list.bullet", .courses)
                tabButton("Accueil", "house", .home)
                tabButton("Emploi du temps", "calendar", .calendar)
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: tab)
            .uiPadding(3)
            .background(Color.soft, in: Capsule())
        }
        .uiPadding(.horizontal, 14)
        .uiHeight(48)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { barWidth = geo.size.width }
                .onChange(of: geo.size.width) { _, w in barWidth = w }
        })
    }

    /// Tâches en cours (transcription, mise en page) : texte si la place le permet, sinon une icône animée.
    @ViewBuilder private var tasks: some View {
        let showTranscription = controller.isActive && state.page != .live && state.page != .home
        let count = (state.rewriteStatus != nil ? 1 : 0) + (showTranscription ? 1 : 0)
        // place à droite des onglets, moins les réglages
        let room = sideRoom - 50 * scale
        let wide = count > 0 && room / CGFloat(count) >= 230 * scale
        if let r = state.rewriteStatus {
            if wide {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(r).lineLimit(1).truncationMode(.tail)
                }
                .uiFont(12.5)
                .foregroundStyle(.secondary)
                .frame(maxWidth: room / CGFloat(count), alignment: .trailing)
                .help(r)
            } else {
                TaskIcon(symbol: "sparkles", tint: .accentColor)
                    .help(r)
            }
        }
        if showTranscription {
            Button { state.go(.live) } label: {
                if wide {
                    HStack(spacing: 6) {
                        Circle().fill(Color.orange).uiFrame(width: 7, height: 7)
                        Text(runningText).lineLimit(1)
                    }
                    .frame(maxWidth: room / CGFloat(count), alignment: .trailing)
                } else {
                    TaskIcon(symbol: "waveform", tint: .orange)
                }
            }
            .buttonStyle(NavButton())
            .help("\(runningText) — voir le texte")
        }
    }

    private func tabButton(_ title: String, _ icon: String, _ page: Page) -> some View {
        let on = tab == page
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                // venant d'un autre menu : on retrouve l'endroit où on l'avait laissé ;
                // déjà dans ce menu : un nouveau clic revient à sa page principale
                if on {
                    if page == .courses { UserDefaults.standard.set("", forKey: "courses.open") }
                    state.reselectedTab = page
                    state.reselectTick += 1
                }
                if page == .home { state.home() } else if state.page != page || on { state.go(page) }
            }
        } label: {
            Label(title, systemImage: icon)
                .uiFont(13, weight: on ? .semibold : .medium)
                .uiPadding(.horizontal, 12)
                .uiHeight(28)
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .background {
                    if on {
                        Capsule().fill(Color.page)
                            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                            .matchedGeometryEffect(id: "onglet", in: tabSpace)
                    }
                }
                .hoverFill(Capsule(), on ? 0 : 0.07)
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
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
                Text(n).uiFont(13)
                if let a = state.noticeAction, a.message == n {
                    Button {
                        a.run()
                        withAnimation { state.notice = nil }
                    } label: {
                        Text(a.label).uiFont(13, weight: .semibold).underline()
                    }
                    .buttonStyle(PressStyle())
                }
                Button { state.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(PressStyle()).foregroundStyle(.secondary)
            }
            .uiPadding(.horizontal, 16)
            .uiPadding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.line))
            .uiPadding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: n) {
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                if state.notice == n { withAnimation { state.notice = nil } }
            }
        }
    }
}

/// Petite icône animée d'une tâche en cours (fenêtre étroite).
struct TaskIcon: View {
    let symbol: String
    var tint: Color = .accentColor
    @State private var spin = false
    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.1, to: 0.8)
                .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .uiFrame(width: 22, height: 22)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: spin)
            Image(systemName: symbol).uiFont(9.5, weight: .semibold).foregroundStyle(tint)
        }
        .uiFrame(width: 28, height: 28)
        .onAppear { spin = true }
    }
}

/// Une nouvelle version est prête : on la propose, sans interrompre une transcription.
struct UpdateBanner: View {
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var controller: SessionController
    @State private var hidden = false

    var body: some View {
        if updater.phase == .ready, let r = updater.release, !hidden {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().uiFrame(width: 26, height: 26)
                    Text("Nouvelle version de Plume").uiFont(13.5, weight: .semibold)
                    Spacer()
                    Button { hidden = true } label: { Image(systemName: "xmark") }
                        .buttonStyle(PressStyle()).foregroundStyle(.secondary)
                }
                if updater.canReplace {
                    Text(controller.isActive ? "Version \(r.build) prête. Elle s'installera quand tu quitteras Plume, ou après la transcription."
                                             : "Version \(r.build) prête. Elle s'installera quand tu quitteras Plume, ou maintenant :")
                        .uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Notes de version") { NSWorkspace.shared.open(r.page) }.buttonStyle(.link).uiFont(12.5)
                        Spacer()
                        Button("Redémarrer") { updater.installLatest(relaunch: true) }
                            .buttonStyle(PrimaryButton(compact: true))
                            .disabled(controller.isActive)
                    }
                } else {
                    Text("Pour que les mises à jour s'installent toutes seules, range Plume dans le dossier Applications.")
                        .uiFont(12.5).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Télécharger") { NSWorkspace.shared.open(r.page) }.buttonStyle(OutlineButton(compact: true))
                    }
                }
            }
            .uiPadding(14)
            .uiFrame(width: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
            .uiPadding(18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}


/// Menu rapide sous la roue : les réglages de tous les jours, puis « Tous les réglages… ».
struct QuickSettings: View {
    var close: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var library: LibraryStore
    @AppStorage(Pref.theme) private var theme = "system"
    @AppStorage(Pref.locale) private var localeID = "fr-FR"
    @State private var locales: [Locale] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach([("light", "Clair", "sun.max"), ("dark", "Sombre", "moon"), ("system", "Auto", "circle.lefthalf.filled")], id: \.0) { t in
                    Button { withAnimation(.easeInOut(duration: 0.2)) { theme = t.0 } } label: {
                        Label(t.1, systemImage: t.2)
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .foregroundStyle(theme == t.0 ? Color.page : Color.primary)
                            .background(theme == t.0 ? Color.primary : Color.soft, in: RoundedRectangle(cornerRadius: 9))
                            .hoverFill(RoundedRectangle(cornerRadius: 9), theme == t.0 ? 0 : 0.06)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(.bottom, 8)
            line("Langue") {
                ChoiceMenu(selection: $localeID,
                           options: locales.isEmpty ? [("fr-FR", "Français")]
                                : locales.map { l in (l.identifier(.bcp47), Locale.current.localizedString(forIdentifier: l.identifier)?.capitalized ?? l.identifier) },
                           plain: true)
            }
            line("Cours") {
                Button {
                    state.settingsSection = .storage
                    state.go(.settings)
                    close()
                } label: {
                    HStack(spacing: 4) {
                        Text(library.location == .local ? "Sur ce Mac" : library.location == .icloud ? "iCloud Drive" : "Autre dossier")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(PressStyle())
            }
            line("Mise à jour") {
                switch updater.phase {
                case .ready:
                    // même taille que le reste du menu (qui ne suit pas l'échelle de l'interface)
                    Button { updater.installLatest(relaunch: true) } label: {
                        Text("Redémarrer")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.page)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Color.primary, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(PressStyle())
                case .checking, .downloading:
                    ProgressView().controlSize(.small)
                default:
                    HStack(spacing: 6) {
                        Text("Version \(updater.currentBuild)").foregroundStyle(.secondary)
                        Button { Task { await updater.check(manual: true) } } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(PressStyle())
                            .help("Rechercher une mise à jour")
                    }
                }
            }
            Button {
                state.go(.settings)
                close()
            } label: {
                HStack {
                    Text("Tous les réglages…").fontWeight(.medium)
                    Spacer()
                    Text("⌘,").foregroundStyle(.tertiary)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 6)    // la dernière ligne a sa propre hauteur : même espace qu'en haut
        .frame(width: 300)
        .task { locales = await Transcriber.supportedLocales() }
    }

    private func line<C: View>(_ title: String, info: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        HStack {
            Text(title).fixedSize()
            Spacer(minLength: 12)
            content()
        }
        .frame(minHeight: 34)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}
