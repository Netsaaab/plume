import AppKit

/// Défilement au trackpad dans les champs de texte d'une ligne : un texte plus long que le champ
/// se parcourt de gauche à droite en glissant deux doigts, comme dans une zone de texte.
@MainActor
enum TextScroll {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            handle(e) ? nil : e
        }
    }

    private static func handle(_ e: NSEvent) -> Bool {
        // seulement un geste surtout horizontal (le défilement vertical de la page reste normal)
        guard abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY), e.scrollingDeltaX != 0,
              let window = e.window, let content = window.contentView else { return false }
        let p = content.convert(e.locationInWindow, from: nil)
        guard let hit = content.hitTest(p) else { return false }

        // le champ sous le curseur (ou le texte en cours de saisie dedans)
        var field: NSTextField?
        var view: NSView? = hit
        while let v = view {
            if let tf = v as? NSTextField, tf.isEditable { field = tf; break }
            if let tv = v as? NSTextView, tv.isFieldEditor, let tf = tv.delegate as? NSTextField { field = tf; break }
            // une vraie zone de texte (plusieurs lignes) défile déjà toute seule
            if let tv = v as? NSTextView, !tv.isFieldEditor { return false }
            view = v.superview
        }
        guard let field else { return false }
        if field.currentEditor() == nil {
            guard window.makeFirstResponder(field), let ed = field.currentEditor() else { return false }
            ed.selectedRange = NSRange(location: 0, length: 0)
        }
        guard let editor = field.currentEditor() as? NSTextView, let clip = editor.superview as? NSClipView else { return false }
        let maxX = max(0, editor.frame.width - clip.bounds.width)
        guard maxX > 0 else { return true }
        let x = min(max(0, clip.bounds.origin.x - e.scrollingDeltaX), maxX)
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.origin.y))
        return true
    }
}
