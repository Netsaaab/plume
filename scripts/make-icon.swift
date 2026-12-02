// Dessine l'icône de l'application (1024 px) : swift make-icon.swift sortie.png
import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext
// fond : carré arrondi presque noir
let inset: CGFloat = 100
let rect = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let bg = NSBezierPath(roundedRect: rect, xRadius: 185, yRadius: 185)
NSGradient(starting: NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.15, alpha: 1),
           ending: NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.08, alpha: 1))!.draw(in: bg, angle: -90)
// haut-parleur blanc
ctx.setFillColor(NSColor.white.cgColor)
let s = NSBezierPath()
s.move(to: NSPoint(x: 260, y: 430)); s.line(to: NSPoint(x: 360, y: 430)); s.line(to: NSPoint(x: 500, y: 300))
s.line(to: NSPoint(x: 500, y: 724)); s.line(to: NSPoint(x: 360, y: 594)); s.line(to: NSPoint(x: 260, y: 594)); s.close()
NSColor.white.setFill(); s.fill()
// lignes de texte orange (la transcription)
NSColor(calibratedRed: 0.91, green: 0.35, blue: 0.05, alpha: 1).setFill()
for (i, w) in [250.0, 190.0, 220.0].enumerated() {
    let y = 630 - CGFloat(i) * 110
    NSBezierPath(roundedRect: CGRect(x: 570, y: y, width: CGFloat(w), height: 54), xRadius: 27, yRadius: 27).fill()
}
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
