import SwiftUI
import WebKit

/// État du lecteur vidéo trouvé dans la page.
struct MediaState: Equatable {
    var pos: Double = 0
    var dur: Double = 0
    var rate: Double = 1
    var paused = true
    var count = 0
    var at = Date.distantPast
}

/// Navigateur intégré : les connexions (EPI, Moodle…) sont gardées d'une fois sur l'autre.
@MainActor
final class BrowserModel: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    @Published var address: String = UserDefaults.standard.string(forKey: "lastURL") ?? ""
    @Published var pageTitle = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false
    @Published var media = MediaState()
    /// Adresses de médias vues par la page (lecteur, flux HLS, fichiers)
    @Published var sources: [String] = []
    private var sourcePage: String?
    var onEnded: (() -> Void)?
    var onMedia: ((MediaState) -> Void)?

    private var mediaFrame: WKFrameInfo?

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.preferences.isElementFullscreenEnabled = true
        let ucc = WKUserContentController()
        ucc.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        cfg.userContentController = ucc
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        ucc.add(WeakHandler(self), name: "cours")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isInspectable = true
        if let u = URL(string: address), !address.isEmpty { webView.load(URLRequest(url: u)) }
    }

    func go() {
        var text = address.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if !text.contains("://") {
            text = text.contains(".") && !text.contains(" ") ? "https://" + text
                : "https://duckduckgo.com/?q=" + (text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text)
        }
        if let u = URL(string: text) { webView.load(URLRequest(url: u)) }
    }

    // Commandes envoyées au lecteur vidéo de la page (dans le bon cadre, même en iframe)
    func command(_ cmd: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: cmd), let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.__coursCmd && window.__coursCmd(\(json))"
        if let frame = mediaFrame {
            webView.evaluateJavaScript(js, in: frame, in: .page) { _ in }
        } else {
            webView.evaluateJavaScript(js) { _, _ in }
        }
    }

    /// Meilleure source téléchargeable : flux HLS, sinon fichier audio/vidéo.
    var bestSource: MediaSource? {
        let urls = sources.compactMap { URL(string: $0) }.filter { $0.scheme == "https" || $0.scheme == "http" }
        let hls = urls.filter { $0.pathExtension.lowercased() == "m3u8" }
        let keywords = ["master", "index", "playlist", "manifest"]
        if let master = hls.last(where: { u in keywords.contains { u.lastPathComponent.lowercased().contains($0) } }) ?? hls.first {
            return .hls(master)
        }
        let files = urls.filter { ["mp4", "m4a", "mp3", "mov", "m4v", "aac", "wav"].contains($0.pathExtension.lowercased()) }
        return files.last.map { .file($0) }
    }

    /// Prépare un téléchargeur qui réutilise la connexion du navigateur (cookies, identité).
    func makeFetcher() async -> Fetcher {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        let ua = (try? await webView.evaluateJavaScript("navigator.userAgent") as? String) ?? "Mozilla/5.0 (Macintosh)"
        return Fetcher(cookies: cookies, userAgent: ua, referer: sourcePage ?? webView.url?.absoluteString)
    }

    // MARK: WKScriptMessageHandler
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let t = body["t"] as? String else { return }
        if t == "sources", let list = body["list"] as? [String] {
            var merged = sources
            for u in list where !merged.contains(u) { merged.append(u) }
            if merged != sources { sources = Array(merged.suffix(60)) }
            if let p = body["page"] as? String, message.frameInfo.isMainFrame || sourcePage == nil { sourcePage = p }
            return
        }
        if t == "media" {
            let count = body["count"] as? Int ?? 0
            let dur = body["dur"] as? Double ?? 0
            // on garde le cadre qui contient la plus longue vidéo
            if mediaFrame == nil || dur >= media.dur - 1 || Date().timeIntervalSince(media.at) > 3 {
                mediaFrame = message.frameInfo
                media = MediaState(pos: body["pos"] as? Double ?? 0, dur: dur, rate: body["rate"] as? Double ?? 1,
                                   paused: body["paused"] as? Bool ?? true, count: count, at: Date())
                onMedia?(media)
            }
        } else if t == "ended" {
            onEnded?()
        }
    }

    // MARK: Navigation
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        update()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
        update()
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        mediaFrame = nil
        media = MediaState()
        sources = []
        sourcePage = nil
        update()
    }
    private func update() {
        pageTitle = webView.title ?? ""
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let u = webView.url?.absoluteString, u.hasPrefix("http") {
            address = u
            UserDefaults.standard.set(u, forKey: "lastURL")
        }
    }
    // Liens « nouvel onglet » : ouverts dans la même vue
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    /// Script injecté dans chaque cadre : trouve les lecteurs, rend compte de leur position, obéit aux commandes.
    static let script = #"""
    (() => {
      if (window.__coursInstalled) return;
      window.__coursInstalled = true;
      const post = (m) => { try { window.webkit.messageHandlers.cours.postMessage(m); } catch (e) {} };
      const all = () => {
        const found = [...document.querySelectorAll('video, audio')];
        const walk = (root) => { for (const el of root.querySelectorAll('*')) if (el.shadowRoot) { found.push(...el.shadowRoot.querySelectorAll('video, audio')); walk(el.shadowRoot); } };
        try { walk(document); } catch (e) {}
        return found;
      };
      const best = () => {
        let b = null, score = -1;
        for (const m of all()) {
          const s = (m.paused ? 0 : 1e9) + (isFinite(m.duration) ? m.duration : 0) + (m.videoWidth || 0);
          if (s > score) { score = s; b = m; }
        }
        return b;
      };
      try { performance.setResourceTimingBufferSize(5000); } catch (e) {}
      const sources = () => {
        const s = new Set();
        for (const m of all()) {
          const u = m.currentSrc || m.src;
          if (u && /^https?:/.test(u)) s.add(u);
          for (const x of m.querySelectorAll ? m.querySelectorAll('source') : []) if (x.src && /^https?:/.test(x.src)) s.add(x.src);
        }
        try { for (const e of performance.getEntriesByType('resource')) if (/\.(m3u8|mp4|m4a|mp3|mov|m4v|aac)(\?|#|$)/i.test(new URL(e.name).pathname + '?')) s.add(e.name); } catch (e) {}
        try { if (window.videojs && videojs.getPlayers) for (const p of Object.values(videojs.getPlayers())) { const u = p && p.currentSrc && p.currentSrc(); if (u && /^https?:/.test(u)) s.add(u); } } catch (e) {}
        return [...s].slice(-30);
      };
      setInterval(() => { const list = sources(); if (list.length) post({ t: 'sources', list, page: location.href }); }, 3000);
      let speed = 0;
      setInterval(() => {
        const m = best();
        if (!m) return;
        if (speed && !m.paused && Math.abs(m.playbackRate - speed) > 0.01) { m.preservesPitch = false; m.webkitPreservesPitch = false; m.playbackRate = speed; }
        post({ t: 'media', pos: m.currentTime, dur: isFinite(m.duration) ? m.duration : 0, rate: m.playbackRate, paused: m.paused, count: all().length });
      }, 500);
      document.addEventListener('ended', (e) => { if (e.target === best() || all().includes(e.target)) post({ t: 'ended' }); }, true);
      window.__coursCmd = (c) => {
        const m = best();
        if (!m) return false;
        if (c.speed !== undefined) {
          speed = c.speed > 1 ? c.speed : 0;
          m.preservesPitch = !(c.speed > 1); m.webkitPreservesPitch = !(c.speed > 1);
          m.playbackRate = c.speed || 1;
        }
        if (c.startAt !== undefined && c.startAt !== null) {
          const go = () => { try { m.currentTime = Math.max(0, Math.min(c.startAt, isFinite(m.duration) ? m.duration - 1 : c.startAt)); } catch (e) {} };
          if (m.readyState >= 1) go(); else m.addEventListener('loadedmetadata', go, { once: true });
        }
        if (c.play) m.play().catch(() => {});
        if (c.pause) m.pause();
        return true;
      };
    })();
    """#
}

/// Évite que WKUserContentController retienne le modèle indéfiniment.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(ucc, didReceive: message)
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
