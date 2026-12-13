import AppKit
import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x3b82f6
        self.init(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }

    /// Fond des pages (blanc en clair, gris foncé en sombre).
    static let page = Color(nsColor: .textBackgroundColor)
    static let line = Color.primary.opacity(0.09)
    static let soft = Color.primary.opacity(0.04)
    static let softer = Color.primary.opacity(0.025)
    /// Bande des boutons de la fenêtre : gris bleuté clair en thème clair, anthracite en thème sombre.
    static let titleBand = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.17, green: 0.18, blue: 0.20, alpha: 1)
            : NSColor(srgbRed: 0.91, green: 0.92, blue: 0.94, alpha: 1)
    })

    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .systemBlue
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

extension Subject {
    var color: Color { Color(hex: colorHex) }
    /// Texte lisible posé sur la couleur de la matière (noir sur les couleurs claires).
    var onColor: Color { Self.onColor(colorHex) }

    static func onColor(_ hex: String) -> Color {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0
        let r = Double((v >> 16) & 0xff) / 255, g = Double((v >> 8) & 0xff) / 255, b = Double(v & 0xff) / 255
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.62 ? Color.black.opacity(0.85) : Color.white
    }
}

/// Taille du texte des cours (réglage).
enum TextSize {
    static func body(_ v: Int) -> CGFloat { [14, 16, 18][max(0, min(2, v))] }
}

// MARK: - Boutons

/// Bouton principal : noir en clair, blanc en sombre.
struct PrimaryButton: ButtonStyle {
    var tint: Color? = nil
    /// Petite taille, à la hauteur des boutons secondaires compacts.
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(compact ? 12.5 : 13.5, weight: .semibold)
            .uiPadding(.horizontal, compact ? 10 : 16)
            .uiHeight(compact ? 28 : 36)
            .foregroundStyle(tint == nil ? Color.page : Color.white)
            .background(tint ?? Color.primary, in: RoundedRectangle(cornerRadius: compact ? 7 : 10))
            .hoverDim()
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Bouton secondaire : bordure fine.
struct OutlineButton: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(compact ? 12.5 : 13.5)
            .uiPadding(.horizontal, compact ? 10 : 13)
            .uiHeight(compact ? 28 : 34)
            .background(Color.page, in: RoundedRectangle(cornerRadius: compact ? 8 : 9))
            .hoverFill(RoundedRectangle(cornerRadius: compact ? 8 : 9))
            .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 9).stroke(Color.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Bouton de la barre du haut.
struct NavButton: ButtonStyle {
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(13, weight: .medium)
            .uiPadding(.horizontal, 11)
            .uiHeight(32)
            .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.75))
            .background(active ? Color.soft : (configuration.isPressed ? Color.softer : Color.clear), in: RoundedRectangle(cornerRadius: 9))
            .hoverFill(RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Pastille (filtres, choix rapides).
struct ChipButton: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .uiFont(12.5)
            .uiPadding(.horizontal, 11)
            .uiHeight(28)
            .foregroundStyle(selected ? Color.page : Color.primary)
            .background(selected ? Color.primary : Color.page, in: Capsule())
            .hoverFill(Capsule(), selected ? 0 : 0.07)
            .overlay(Capsule().stroke(selected ? Color.clear : Color.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - Conteneurs

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    @Environment(\.bareCard) private var bare
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bare ? Color.clear : Color.page, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(bare ? Color.clear : Color.line))
    }
}

private struct BareCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Dans une fenêtre (feuille), la carte n'a pas son propre cadre : la fenêtre en sert.
    var bareCard: Bool {
        get { self[BareCardKey.self] }
        set { self[BareCardKey.self] = newValue }
    }
}

/// Sélecteur en pilule (segments), comme dans la maquette.
struct PillPicker<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var space
    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.0) { opt in
                let value = opt.0
                let on = selection == value
                Button { selection = value } label: {
                    Text(opt.1)
                        .uiFont(12.5, weight: on ? .medium : .regular)
                        .uiPadding(.horizontal, 12)
                        .uiHeight(26)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7).fill(Color.page)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "choix", in: space)
                            }
                        }
                        .hoverFill(RoundedRectangle(cornerRadius: 7), on ? 0 : 0.07)
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .uiPadding(3)
        .background(Color.soft, in: RoundedRectangle(cornerRadius: 10))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selection)
    }
}

/// Bouton sans décor qui s'enfonce légèrement au clic.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Mise en page « qui va à la ligne » (pastilles).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(maxW, widest), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Petit carré de couleur d'une matière.
struct SubjectDot: View {
    var color: Color
    var size: CGFloat = 10
    var square = false
    var body: some View {
        RoundedRectangle(cornerRadius: square ? size * 0.3 : size / 2)
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Champ de recherche discret.
struct SearchField: View {
    var prompt = "Rechercher"
    @Binding var text: String
    /// Le curseur s'y place dès l'apparition (ouverte avec ⌘F).
    var autofocus = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").uiFont(12).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).uiFont(13).fixedSize(horizontal: false, vertical: true)
                .focused($focused)
                .onAppear { if autofocus { DispatchQueue.main.async { focused = true } } }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(PressStyle())
            }
        }
        .uiPadding(.horizontal, 10)
        .uiHeight(28)
        .background(Color.soft, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Interrupteur avec intitulé, sur une ligne de réglage.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    /// Explication, affichée en passant sur le petit « i ».
    var info: String? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title).uiFont(13.5)
                    if let info { InfoDot(text: info) }
                }
                if let detail { Text(detail).uiFont(12).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            trailing
        }
        // même hauteur pour toutes les lignes, quel que soit le contrôle à droite
        .frame(minHeight: 28)
    }
}

// MARK: - Menus de dossiers

/// Contenu d'un menu de rangement : les matières, et leurs sous-dossiers en sous-menus.
struct FolderMenuItems: View {
    var onPick: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    var body: some View {
        ForEach(library.roots) { r in
            FolderMenuNode(folder: r, onPick: onPick)
        }
        if library.roots.isEmpty { Text("Aucune matière pour l'instant") }
    }
}

struct FolderMenuNode: View {
    let folder: Subject
    var onPick: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    var body: some View {
        let kids = library.children(of: folder.id)
        if kids.isEmpty {
            Button(folder.name) { onPick(folder.id) }
        } else {
            Menu(folder.name) {
                Button("Dans « \(folder.name) »") { onPick(folder.id) }
                Divider()
                ForEach(kids) { k in
                    AnyView(FolderMenuNode(folder: k, onPick: onPick))
                }
            }
        }
    }
}

/// Choix d'un type de séance (CM, TD, TP…).
struct KindPicker: View {
    @Binding var kind: String
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var state: AppState
    @State private var creating = false
    @State private var revision = 0      // rafraîchit la liste après un ajout

    var body: some View {
        let _ = revision
        let list = Kinds.all.contains(kind) || kind.isEmpty ? Kinds.all : Kinds.all + [kind]
        // une liste, comme pour les matières, et un « + » pour en créer un
        HStack(spacing: 6) {
            Menu {
                ForEach(list, id: \.self) { k in Button((k == kind ? "✓ " : "") + k) { kind = k } }
                Divider()
                Button("Nouveau type…") { creating = true }
                if !kind.isEmpty { Button("Sans type") { kind = "" } }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "tag").foregroundStyle(.secondary)
                    Text(kind.isEmpty ? "Sans type" : kind)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .uiPadding(.horizontal, 12)
            .uiHeight(32)
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
            PlusButton(help: "Nouveau type de séance") { creating = true }
        }
        .popover(isPresented: $creating, arrowEdge: .bottom) {
            KindForm { new in
                if let new { kind = new }
                creating = false
                revision += 1
            }
            .environmentObject(library).environmentObject(state)
        }
    }
}


// MARK: - Taille de l'interface, qui suit celle de la fenêtre

private struct UIScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    /// 1 pour une fenêtre de 1180 × 780 ; plus grand quand on agrandit la fenêtre, plus petit quand on la rétrécit.
    var uiScale: CGFloat {
        get { self[UIScaleKey.self] }
        set { self[UIScaleKey.self] = newValue }
    }
}

enum UIScale {
    static let choices: [(String, String)] = [("auto", "Suit la fenêtre"), ("1", "Normale"), ("1.15", "Grande"), ("1.3", "Très grande")]

    static func value(for size: CGSize, pref: String) -> CGFloat {
        if let fixed = Double(pref) { return CGFloat(fixed) }
        guard size.width > 0, size.height > 0 else { return 1 }
        let s = min(size.width / 1180, size.height / 780)
        // par paliers, pour ne pas tout redessiner à chaque pixel
        let stepped = (s * 20).rounded() / 20
        return min(1.4, max(0.9, stepped))
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.uiScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

private struct ScaledHeight: ViewModifier {
    @Environment(\.uiScale) private var scale
    let height: CGFloat
    func body(content: Content) -> some View { content.frame(height: height * scale) }
}

private struct ScaledMaxWidth: ViewModifier {
    @Environment(\.uiScale) private var scale
    let width: CGFloat
    let alignment: Alignment
    func body(content: Content) -> some View { content.frame(maxWidth: width * scale, alignment: alignment) }
}

private struct ScaledFrame: ViewModifier {
    @Environment(\.uiScale) private var scale
    let width: CGFloat?
    let height: CGFloat?
    func body(content: Content) -> some View {
        content.frame(width: width.map { $0 * scale }, height: height.map { $0 * scale })
    }
}

private struct ScaledPadding: ViewModifier {
    @Environment(\.uiScale) private var scale
    let edges: Edge.Set
    let length: CGFloat
    func body(content: Content) -> some View { content.padding(edges, length * scale) }
}

extension View {
    func uiFrame(width: CGFloat? = nil, height: CGFloat? = nil) -> some View {
        modifier(ScaledFrame(width: width, height: height))
    }
    func uiPadding(_ edges: Edge.Set, _ length: CGFloat) -> some View { modifier(ScaledPadding(edges: edges, length: length)) }
    func uiPadding(_ length: CGFloat) -> some View { modifier(ScaledPadding(edges: .all, length: length)) }
    func uiFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design))
    }
    func uiHeight(_ height: CGFloat) -> some View { modifier(ScaledHeight(height: height)) }
    func uiMaxWidth(_ width: CGFloat, alignment: Alignment = .center) -> some View {
        modifier(ScaledMaxWidth(width: width, alignment: alignment))
    }
}


/// Petit « + » carré à côté d'une liste (nouvelle matière, nouveau type).
struct PlusButton: View {
    var help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "plus").uiFont(12, weight: .semibold)
                .uiFrame(width: 32, height: 32)
                .hoverFill(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
    }
}


// MARK: - Survol : les boutons réagissent quand le curseur passe dessus

private struct HoverFill<S: Shape>: ViewModifier {
    let shape: S
    let amount: Double
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .overlay(shape.fill(Color.primary.opacity(hover ? amount : 0)).allowsHitTesting(false))
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

private struct HoverDim: ViewModifier {
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .opacity(hover ? 0.85 : 1)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.12), value: hover)
    }
}

extension View {
    /// Voile léger au survol.
    func hoverFill<S: Shape>(_ shape: S, _ amount: Double = 0.07) -> some View {
        modifier(HoverFill(shape: shape, amount: amount))
    }
    /// Bouton plein : un peu plus clair au survol.
    func hoverDim() -> some View { modifier(HoverDim()) }
}


/// Petit « i » : l'explication apparaît quand le curseur passe dessus.
struct InfoDot: View {
    let text: String
    @State private var show = false
    @State private var hovering = false
    var body: some View {
        Image(systemName: "info.circle")
            .uiFont(11.5)
            .foregroundStyle(hovering ? Color.primary.opacity(0.75) : Color.secondary.opacity(0.7))
            .contentShape(Rectangle().inset(by: -4))
            .onHover { h in
                hovering = h
                if h {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { if hovering { show = true } }
                } else {
                    show = false
                }
            }
            .popover(isPresented: $show, arrowEdge: .top) {
                Text(text)
                    .uiFont(12.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .uiPadding(12)
                    .frame(width: 270, alignment: .leading)
            }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}


/// Menu de barre d'outils : même taille, même police et même cadre qu'un bouton secondaire compact
/// (et il suit l'échelle de l'interface).
extension View {
    /// Fond plein pour une petite fenêtre (sinon, en mode sombre, la page se devine à travers).
    func opaquePopover() -> some View {
        self.background(Color.page).presentationBackground(Color.page)
    }
}

/// Un choix dans une liste, avec le même bouton que les autres menus de Plume (à la place du menu système).
struct ChoiceMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var icon: String? = nil
    /// Lignes de séparation : après ces valeurs.
    var dividerAfter: Set<Value> = []
    /// Sans cadre, en texte gris (lignes du panneau rapide, comme « Autre dossier › »).
    var plain = false
    var body: some View {
        let title = options.first { $0.0 == selection }?.1 ?? options.first?.1 ?? ""
        if plain {
            Menu { items } label: {
                HStack(spacing: 4) {
                    Text(title).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        } else {
            ToolMenu(icon: icon, title: title) { items }
        }
    }
    @ViewBuilder private var items: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { _, o in
            Button((o.0 == selection ? "✓ " : "") + o.1) { selection = o.0 }
            if dividerAfter.contains(o.0) { Divider() }
        }
    }
}

struct ToolMenu<Content: View>: View {
    var icon: String? = nil
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        Menu { content } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).uiFont(11.5) }
                Text(title).lineLimit(1)
                Image(systemName: "chevron.down").uiFont(9, weight: .semibold).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(OutlineButton(compact: true))
        .menuIndicator(.hidden)
        .fixedSize()
    }
}
