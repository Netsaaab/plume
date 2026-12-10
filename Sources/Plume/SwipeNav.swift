import AppKit
import WebKit

/// Précédent / Suivant au trackpad, comme dans Safari : glisser deux doigts vers la droite revient en arrière,
/// vers la gauche va à la page suivante (selon le réglage « Balayer entre les pages » du Mac) ;
/// le balayage à trois doigts marche aussi s'il est choisi dans les réglages du trackpad.
@MainActor
enum SwipeNav {
    private static var monitor: Any?

    static func install(_ state: AppState) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .scrollWheel]) { [weak state] e in
            guard let state else { return e }
            return handle(e, state) ? nil : e
        }
    }

    private static func handle(_ e: NSEvent, _ state: AppState) -> Bool {
        if e.type == .swipe {
            guard e.deltaX != 0, !overOwnGestures(e) else { return false }
            // -1 : balayage vers la droite (retour), 1 : vers la gauche (suivant)
            if e.deltaX > 0 { state.forward() } else { state.back() }
            return true
        }
        guard e.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5, !overOwnGestures(e) else { return false }
        let canBack = state.canGoBack, canForward = !state.forwardStack.isEmpty
        guard canBack || canForward else { return false }
        var decided = false
        e.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                          dampenAmountThresholdMin: canForward ? -1 : 0,
                          max: canBack ? 1 : 0) { amount, phase, _, _ in
            guard !decided, phase == .ended, abs(amount) > 0.01 else { return }
            decided = true
            MainActor.assumeIsolated {
                // doigts vers la droite : quantité positive, on revient en arrière
                if amount > 0 { state.back() } else { state.forward() }
            }
        }
        return true
    }

    /// Sous le curseur : un site web, une zone de texte ou un champ qui défile en largeur gardent leur geste.
    private static func overOwnGestures(_ e: NSEvent) -> Bool {
        guard let content = e.window?.contentView else { return true }
        var view = content.hitTest(content.convert(e.locationInWindow, from: nil))
        while let v = view {
            if v is WKWebView || v is NSTextView { return true }
            if let tf = v as? NSTextField, tf.isEditable { return true }
            if let s = v as? NSScrollView, s.hasHorizontalScroller, let doc = s.documentView,
               doc.frame.width > s.contentView.bounds.width + 1 { return true }
            view = v.superview
        }
        return false
    }
}
