// Dessine l'icône de Plume (1024 px) : swift make-icon.swift sortie.png
// Une plume anthracite qui écrit deux lignes, sur un fond rose poudré.
import AppKit

let size: CGFloat = 1024
let inset: CGFloat = 100
let side = size - 2 * inset
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// repère comme celui de la maquette (SVG 100 × 100, axe vertical vers le bas)
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: inset + x * side / 100, y: inset + y * side / 100) }

// fond : carré arrondi, dégradé rose poudré → rose
let rect = CGRect(x: inset, y: inset, width: side, height: side)
let bg = CGPath(roundedRect: rect, cornerWidth: side * 0.225, cornerHeight: side * 0.225, transform: nil)
ctx.saveGState()
ctx.addPath(bg)
ctx.clip()
let colors = [NSColor(srgbRed: 0.984, green: 0.812, blue: 0.910, alpha: 1).cgColor,
              NSColor(srgbRed: 0.957, green: 0.447, blue: 0.714, alpha: 1).cgColor] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: p(0, 0), end: p(100, 100), options: [])
// léger reflet en haut
ctx.setFillColor(NSColor(white: 1, alpha: 0.12).cgColor)
ctx.fillEllipse(in: CGRect(origin: p(-20, -40), size: CGSize(width: side * 1.1, height: side * 0.7)))
ctx.restoreGState()

let ink = NSColor(srgbRed: 0.122, green: 0.161, blue: 0.216, alpha: 1).cgColor
ctx.setFillColor(ink)

// la plume
let feather = CGMutablePath()
feather.move(to: p(70, 14))
feather.addCurve(to: p(36, 52), control1: p(52, 18), control2: p(40, 32))
feather.addLine(to: p(41, 54))
feather.addCurve(to: p(70, 14), control1: p(45, 38), control2: p(54, 26))
feather.closeSubpath()
ctx.addPath(feather)
ctx.fillPath()

// la pointe
let nib = CGMutablePath()
nib.move(to: p(36, 52))
nib.addLine(to: p(33, 61))
nib.addLine(to: p(40, 55))
nib.closeSubpath()
ctx.addPath(nib)
ctx.fillPath()

// les lignes écrites
func line(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ alpha: CGFloat) {
    ctx.setFillColor(NSColor(srgbRed: 0.122, green: 0.161, blue: 0.216, alpha: alpha).cgColor)
    let r = CGRect(origin: p(x, y), size: CGSize(width: w * side / 100, height: 5 * side / 100))
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.height / 2, cornerHeight: r.height / 2, transform: nil))
    ctx.fillPath()
}
line(20, 66, 60, 1)
line(20, 76, 44, 0.6)

img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
