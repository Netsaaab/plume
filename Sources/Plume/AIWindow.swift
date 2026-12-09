import AppKit
import SwiftUI
import WebKit

/// Ce qu'ouvre la fenêtre « Mise en page IA » : un ou plusieurs cours.
struct AIWindowPayload: Codable, Hashable {
    var ids: [UUID]
}

/// Mise en page IA, dans l'app : à gauche le style et l'IA, à droite le cours mis en forme (à copier pour le coller
/// à la suite de son cours) ou le site de son IA. Dans la page d'un cours (`inCourse`) ou seule (plusieurs cours).
struct AIWindowView: View {
    let payload: AIWindowPayload
    var inCourse = false
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var selected: UUID?
    @State private var web: (site: FreeChat, prompt: String)?

    private var courses: [Session] { payload.ids.compactMap { library.session($0) } }
    private var current: Session? { courses.first { $0.id == selected } ?? courses.first }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if !inCourse { header }
                if courses.count > 1 { courseList }
                ScrollView {
                    if let c = current {
                        RewriteSheet(target: RewriteTarget(sessionIDs: courses.count > 1 ? courses.map(\.id) : [c.id], label: c.title),
                                     embedded: true) { site, prompt in
                            withAnimation(.easeInOut(duration: 0.25)) {
                                web = prompt.isEmpty ? nil : (site, prompt)
                            }
                        }
                        .id(c.id)
                    }
                }
            }
            .uiFrame(width: 390)
            .background(Color.softer)
            Rectangle().fill(Color.line).frame(width: 1)
            Group {
                if let web {
                    AIWebPane(site: web.site, prompt: web.prompt, sessionID: current?.id, topInset: 10) {
                        withAnimation(.easeInOut(duration: 0.25)) { self.web = nil }
                    }
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                } else if let c = current {
                    RewritePanel(session: c)
                        .transition(.opacity)
                } else {
                    Text("Ce cours n'existe plus.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.page)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.line))
        .onAppear { selected = payload.ids.first }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").uiFont(16).foregroundStyle(.purple)
                .uiFrame(width: 34, height: 34).background(Color.page, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 1) {
                Text("Mise en page IA").uiFont(16, weight: .bold)
                Text(courses.count > 1 ? "\(courses.count) cours" : current?.title ?? "")
                    .uiFont(12).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .uiPadding(.horizontal, 18)
        .uiPadding(.top, 16)
        .uiPadding(.bottom, 6)
    }

    private var courseList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(courses) { s in
                Button { withAnimation(.easeInOut(duration: 0.2)) { selected = s.id; web = nil } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: s.rewrites.isEmpty ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(s.rewrites.isEmpty ? Color.secondary : Color.green)
                        Text(s.title).uiFont(12.5).lineLimit(1)
                        Spacer()
                        if state.rewritingIDs.contains(s.id) { ProgressView().controlSize(.mini) }
                    }
                    .uiPadding(.horizontal, 10).uiPadding(.vertical, 6)
                    .background(s.id == current?.id ? Color.page : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .hoverFill(RoundedRectangle(cornerRadius: 8), s.id == current?.id ? 0 : 0.05)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .uiPadding(.horizontal, 12)
        .uiPadding(.vertical, 6)
    }
}

/// Le site de l'IA (ChatGPT, Claude, Gemini…), dans la fenêtre : on y est connecté une fois pour toutes.
struct AIWebPane: View {
    let site: FreeChat
    let prompt: String
    let sessionID: UUID?
    var topInset: CGFloat = 30
    /// Ce que fait « Garder la réponse » (quiz, cartes) ; sinon la réponse devient une mise en page du cours.
    var onKeep: ((String) -> String?)? = nil
    var onClose: () -> Void
    @EnvironmentObject var state: AppState
    @StateObject private var model = AIWebModel()
    @State private var message: String?
    @State private var kept = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { onClose() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(PressStyle())
                    .help("Revenir au cours mis en forme")
                Text(site.name).uiFont(13.5, weight: .semibold)
                if model.loading { ProgressView().controlSize(.mini) }
                Spacer()
                Button {
                    model.insert(prompt) { ok in
                        message = ok ? "Cours collé : envoie le message dans \(site.name)."
                                     : "Clique dans la zone de message de \(site.name), puis ⌘V : le cours est copié."
                    }
                } label: { Label("Coller le cours", systemImage: "arrow.down.doc") }
                .buttonStyle(OutlineButton(compact: true))
                Button {
                    let text = NSPasteboard.general.string(forType: .string) ?? ""
                    let failure: String?
                    if let onKeep {
                        failure = onKeep(text)
                    } else {
                        guard let id = sessionID else { return }
                        failure = state.saveWebResult(id, choice: UserDefaults.standard.string(forKey: "ai.lastChoice") ?? "structured",
                                                      custom: UserDefaults.standard.string(forKey: "ai.customPrompt") ?? "",
                                                      site: site, text: text)
                    }
                    if let err = failure {
                        message = err
                    } else {
                        withAnimation { kept = true }
                        message = "Réponse gardée dans Plume."
                        // on revient tout de suite à la mise en page collée
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { onClose() }
                    }
                } label: { Label(kept ? "Gardée" : "Garder la réponse", systemImage: kept ? "checkmark" : "tray.and.arrow.down") }
                .buttonStyle(OutlineButton(compact: true))
                .help("Après avoir cliqué sur « Copier » sous la réponse de \(site.name) : la coller dans Plume et l'afficher")
                Button { NSWorkspace.shared.open(site.url) } label: { Image(systemName: "safari") }
                    .buttonStyle(OutlineButton(compact: true))
                    .help("Ouvrir \(site.name) dans ton navigateur (si la connexion ne marche pas ici)")
            }
            .uiPadding(.horizontal, 14)
            .uiPadding(.top, topInset)
            .uiPadding(.bottom, 8)
            if let message {
                Text(message).uiFont(12).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .uiPadding(.horizontal, 16).uiPadding(.bottom, 6)
                    .transition(.opacity)
            }
            AIWebView(model: model, url: site.url)
        }
        .onAppear { message = "Le cours et la consigne sont copiés. Connecte-toi si besoin, puis « Coller le cours » (ou ⌘V) et envoie. Copie ensuite la réponse pour la coller dans ton cours." }
        .animation(.easeInOut(duration: 0.2), value: message)
    }
}

@MainActor
final class AIWebModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var loading = false
    let view: WKWebView

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()       // connexion gardée d'une fois sur l'autre
        view = WKWebView(frame: .zero, configuration: config)
        // les sites de connexion (Google…) refusent parfois les fenêtres intégrées : on se présente comme Safari
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
    }

    func load(_ url: URL) {
        if view.url == nil { view.load(URLRequest(url: url)) }
    }

    /// Écrit le cours dans la zone de message du site (sinon : ⌘V, le cours est copié).
    func insert(_ text: String, done: @escaping (Bool) -> Void) {
        guard let data = try? JSONEncoder().encode(text), let json = String(data: data, encoding: .utf8) else { done(false); return }
        let js = """
        (function() {
          const t = \(json);
          const el = document.querySelector('#prompt-textarea, div[contenteditable="true"], textarea');
          if (!el) return false;
          el.focus();
          if (el.tagName === 'TEXTAREA') {
            const set = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
            set.call(el, t);
            el.dispatchEvent(new Event('input', { bubbles: true }));
          } else {
            document.execCommand('insertText', false, t);
          }
          return true;
        })();
        """
        view.evaluateJavaScript(js) { result, _ in
            Task { @MainActor in done((result as? Bool) == true) }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in self.loading = true }
    }
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.loading = false }
    }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.loading = false }
    }

    /// Fenêtres de connexion (« Se connecter avec… ») : ouvertes dans la même vue.
    nonisolated func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                             for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            Task { @MainActor in webView.load(URLRequest(url: url)) }
        }
        return nil
    }
}

struct AIWebView: NSViewRepresentable {
    @ObservedObject var model: AIWebModel
    let url: URL
    func makeNSView(context: Context) -> WKWebView {
        model.load(url)
        return model.view
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
