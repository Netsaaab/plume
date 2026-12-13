import AppKit
import PDFKit
import SwiftUI

// MARK: - Petits éléments : icône de fichier, pastille « suivi »

/// L'icône d'un document : une feuille avec son format (« PDF », « DOCX »…).
struct FileBadge: View {
    let doc: ImportedDoc
    var scale: CGFloat = 1
    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 4 * scale)
                .fill(Color.page)
                .overlay(RoundedRectangle(cornerRadius: 4 * scale).stroke(Color.primary.opacity(0.18)))
            Text(doc.badge)
                .font(.system(size: 6 * scale, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.white)
                .padding(.horizontal, 2 * scale)
                .padding(.vertical, 0.5 * scale)
                .background(doc.badgeColor, in: RoundedRectangle(cornerRadius: 2 * scale))
                .padding(.bottom, 3.5 * scale)
        }
        .uiFrame(width: 22 * scale, height: 26 * scale)
    }
}

/// « ↻ suivi » ou « plus suivi ».
struct FollowPill: View {
    let doc: ImportedDoc
    var body: some View {
        if doc.follow {
            let lost = doc.missing
            HStack(spacing: 3) {
                if !lost { Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 8.5, weight: .bold)) }
                Text(lost ? "plus suivi" : "suivi")
            }
            .uiFont(10.5, weight: .semibold)
            .foregroundStyle(lost ? Color.secondary : Color(hex: "#047857"))
            .uiPadding(.horizontal, 7)
            .uiHeight(18)
            .background(lost ? Color.soft : Color(hex: "#10b981").opacity(0.14), in: Capsule())
            .help(lost ? "Le fichier est introuvable : le cours reste tel quel" : "Quand le fichier change sur ton Mac, le cours se met à jour")
        }
    }
}

// MARK: - « À ranger » au-dessus des matières (290, 291)

struct ToFileBand: View {
    let items: [Session]
    @AppStorage("courses.toFileOpen") private var open = false
    private let tint = Color(hex: "#2563eb")

    var body: some View {
        VStack(spacing: 0) {
            if items.count == 1, let s = items.first {
                ToFileLine(session: s, single: true)
            } else {
                Button { withAnimation(.easeInOut(duration: 0.18)) { open.toggle() } } label: {
                    HStack(spacing: 10) {
                        HStack(spacing: -7) {
                            ForEach(items.prefix(2)) { s in ToFileIcon(session: s) }
                        }
                        Text("\(items.count) \(items.allSatisfy(\.isDocument) ? "documents" : "cours") à ranger")
                            .uiFont(13.5, weight: .semibold).foregroundStyle(tint)
                        Spacer(minLength: 8)
                        HStack(spacing: 5) {
                            Text("Ranger")
                            Image(systemName: open ? "chevron.up" : "chevron.down").uiFont(9, weight: .semibold).foregroundStyle(.secondary)
                        }
                        .uiFont(12.5)
                        .uiPadding(.horizontal, 10)
                        .uiHeight(28)
                        .background(Color.page, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                    }
                    .uiPadding(.horizontal, 14)
                    .uiFrame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                if open {
                    VStack(spacing: 0) {
                        ForEach(items) { s in
                            Rectangle().fill(tint.opacity(0.18)).frame(height: 1)
                            ToFileLine(session: s, single: false)
                        }
                    }
                    .background(Color.page)
                    .transition(.opacity)
                }
            }
        }
        .background(tint.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tint.opacity(open && items.count > 1 ? 0.7 : 0.3), lineWidth: open && items.count > 1 ? 1.5 : 1))
    }
}

struct ToFileIcon: View {
    let session: Session
    var body: some View {
        if let d = session.document {
            FileBadge(doc: d)
        } else {
            Image(systemName: "waveform")
                .uiFont(10.5, weight: .semibold)
                .foregroundStyle(.secondary)
                .uiFrame(width: 22, height: 26)
                .background(Color.page, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.18)))
        }
    }
}

/// Une ligne à ranger : le cours, « suivi », « Ranger… » ; on peut aussi la glisser sur une matière.
struct ToFileLine: View {
    let session: Session
    let single: Bool
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var ranging = false
    @State private var hover = false

    private var meta: String {
        if let d = session.document {
            let n = d.pages > 0 ? (d.isSlides ? "\(d.pages) diapos" : "\(d.pages) page\(d.pages > 1 ? "s" : "")") : d.kindLabel
            let when = Fmt.relativeDay(session.created)
            return "\(n) · importé \(when == Fmt.dayShort.string(from: session.created) ? "le " : "")\(when)"
        }
        if session.analyzing { return "analyse en cours…" }
        if let sug = session.suggestion, let p = state.proposedFolder(sug).flatMap({ library.path(of: $0) }) { return "proposé : \(p)" }
        return Fmt.long(session.duration) + " · " + Fmt.dayShort.string(from: session.when)
    }

    var body: some View {
        HStack(spacing: 11) {
            ToFileIcon(session: session)
            if single {
                Text("À ranger").uiFont(13.5, weight: .semibold).foregroundStyle(Color(hex: "#2563eb"))
                HStack(spacing: 6) {
                    Text(session.title).uiFont(13.5).lineLimit(1)
                    Text(meta).uiFont(11.5).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).uiFont(13.5).lineLimit(1)
                    Text(meta).uiFont(11.5).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let d = session.document { FollowPill(doc: d) }
            Button("Ranger…") { ranging = true }
                .buttonStyle(OutlineButton(compact: true))
                .popover(isPresented: $ranging, arrowEdge: .bottom) {
                    RangePopover(session: session) { ranging = false }
                        .environmentObject(state).environmentObject(library)
                        .opaquePopover()
                }
        }
        .uiPadding(.horizontal, 14)
        .uiFrame(height: single ? 46 : 50)
        .background(hover && !single ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { state.go(.course(session.id)) }
        .draggable("s:" + session.id.uuidString)
        .courseMenu(session)
        .help("Cliquer pour l'ouvrir ; glisser sur une matière pour l'y ranger")
    }
}

/// « Ranger… » : titre, matière, sous-dossier et, pour un document, le suivi (292, interrupteurs de 282).
struct RangePopover: View {
    let session: Session
    var done: () -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @State private var title = ""
    @State private var root: UUID?
    @State private var folder: UUID?
    @State private var follow = true
    @State private var revisions = true

    private func label(_ k: String) -> some View {
        Text(k).uiFont(12).foregroundStyle(.secondary).frame(width: 92 * uiScaleValue, alignment: .leading)
    }
    @Environment(\.uiScale) private var uiScaleValue

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ranger le cours").uiFont(14, weight: .semibold).uiPadding(.bottom, 4)
            HStack(spacing: 10) {
                label("Titre")
                TextField("Titre", text: $title)
                    .textFieldStyle(.plain)
                    .uiFont(13)
                    .uiPadding(.horizontal, 10)
                    .uiHeight(30)
                    .background(Color.page, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.16)))
            }
            HStack(spacing: 10) {
                label("Matière")
                FieldMenu(title: library.subject(root)?.name ?? "Choisir…", color: library.subject(root).map { Color(hex: $0.colorHex) }) {
                    ForEach(library.roots) { r in
                        Button((r.id == root ? "✓ " : "") + r.name) { pick(r.id) }
                    }
                    if !library.roots.isEmpty { Divider() }
                    Button("Nouvelle matière…") {
                        done()
                        state.newSubject(for: session.id)
                    }
                }
            }
            if let r = root {
                let subs = library.descendants(of: r)
                if !subs.isEmpty {
                    HStack(spacing: 10) {
                        label("Sous-dossier")
                        FieldMenu(title: folder.flatMap { library.subject($0)?.name } ?? "Directement dans la matière") {
                            Button((folder == nil ? "✓ " : "") + "Directement dans la matière") { folder = nil }
                            Divider()
                            ForEach(subs) { d in
                                Button((d.id == folder ? "✓ " : "") + (library.path(of: d.id)?.components(separatedBy: " › ").dropFirst().joined(separator: " › ") ?? d.name)) { folder = d.id }
                            }
                        }
                    }
                }
            }
            if session.isDocument {
                VStack(spacing: 0) {
                    switchRow("Suivre le fichier", $follow)
                    Rectangle().fill(Color.line).frame(height: 1)
                    switchRow("Mettre à jour mes révisions", $revisions).disabled(!follow).opacity(follow ? 1 : 0.45)
                }
                .background(Color.page, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.line))
                .uiPadding(.top, 6)
            }
            Button {
                guard let r = root else { return }
                state.file(document: session.id, title: title, folder: folder ?? r, follow: follow, updateRevisions: revisions)
                done()
            } label: {
                Text("Ranger").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButton())
            .disabled(root == nil)
            .keyboardShortcut(.defaultAction)
            .uiPadding(.top, 8)
        }
        .uiPadding(16)
        .frame(width: 380 * uiScaleValue)
        .onAppear {
            title = session.suggestion?.title.isEmpty == false ? session.suggestion!.title : session.title
            follow = session.document?.follow ?? true
            revisions = session.document?.updateRevisions ?? true
            let guess = session.suggestion?.subjectID ?? library.guessSubject(for: session)?.id ?? (library.roots.count == 1 ? library.roots.first?.id : nil)
            if let g = guess { pick(g) }
        }
    }

    private func pick(_ r: UUID) {
        root = r
        let f = session.isDocument ? library.documentFolder(in: r) : library.defaultFolder(root: r, kind: session.suggestion?.kind ?? session.kind)
        folder = f == r ? nil : f
    }

    private func switchRow(_ t: String, _ on: Binding<Bool>) -> some View {
        HStack {
            Text(t).uiFont(13)
            Spacer()
            Toggle("", isOn: on).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
        .uiPadding(.horizontal, 12)
        .uiFrame(height: 38)
    }
}

/// Un menu en champ pleine largeur (bulle « Ranger »).
struct FieldMenu<Content: View>: View {
    let title: String
    var color: Color? = nil
    @ViewBuilder var content: Content
    var body: some View {
        Menu { content } label: {
            HStack(spacing: 7) {
                if let color { Circle().fill(color).uiFrame(width: 8, height: 8) }
                Text(title).uiFont(13).lineLimit(1)
                Spacer(minLength: 6)
                Image(systemName: "chevron.down").uiFont(9, weight: .semibold).foregroundStyle(.secondary)
            }
            .uiPadding(.horizontal, 10)
            .uiHeight(30)
            .frame(maxWidth: .infinity)
            .background(Color.page, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.16)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

// MARK: - L'onglet Document d'un cours importé

/// Les pages du PDF telles quelles, avec leurs vignettes.
struct PDFPagesView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        let pdf = PDFView()
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displaysPageBreaks = true
        pdf.backgroundColor = NSColor.windowBackgroundColor
        let thumbs = PDFThumbnailView()
        thumbs.pdfView = pdf
        thumbs.thumbnailSize = CGSize(width: 64, height: 84)
        thumbs.backgroundColor = .clear
        for v in [thumbs, pdf] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            box.addSubview(v)
        }
        NSLayoutConstraint.activate([
            thumbs.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            thumbs.topAnchor.constraint(equalTo: box.topAnchor),
            thumbs.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            thumbs.widthAnchor.constraint(equalToConstant: 96),
            pdf.leadingAnchor.constraint(equalTo: thumbs.trailingAnchor, constant: 10),
            pdf.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            pdf.topAnchor.constraint(equalTo: box.topAnchor),
            pdf.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        pdf.document = PDFDocument(url: url)
        context.coordinator.pdf = pdf
        context.coordinator.url = url
        return box
    }

    func updateNSView(_ v: NSView, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            context.coordinator.pdf?.document = PDFDocument(url: url)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var pdf: PDFView?
        var url: URL?
    }
}

/// Le menu ⋯ d'un cours importé (280).
struct DocumentMenu: View {
    let session: Session
    @Binding var confirmDelete: Bool
    @Binding var copied: Bool
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        let d = session.document
        Menu {
            Toggle("Suivre le fichier", isOn: Binding(get: { d?.follow ?? false }, set: { state.setDocumentFollow(session.id, follow: $0) }))
            Toggle("Mettre à jour mes révisions", isOn: Binding(get: { d?.updateRevisions ?? false }, set: { state.setDocumentFollow(session.id, revisions: $0) }))
                .disabled(d?.follow != true)
            Divider()
            if let d, let loc = DocFiles.locate(d) {
                Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([loc.url]) }
            } else {
                Button("Retrouver le fichier…") { state.relocateDocument(session.id) }
            }
            Button(copied ? "Copié ✓" : "Copier le texte") {
                CourseExport.copy(session)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            Menu("Ranger dans") {
                FolderMenuItems { state.move(session.id, to: $0) }
                Divider()
                Button("Nouvelle matière…") { state.newSubject(for: session.id) }
                Button("À ranger") { state.move(session.id, to: nil) }
            }
            Divider()
            Button("Supprimer le cours…", role: .destructive) { confirmDelete = true }
        } label: {
            Image(systemName: "ellipsis")
                .uiFont(13)
                .uiFrame(width: 28, height: 28)
                .hoverFill(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.line))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Suivi du fichier, Finder, copier, ranger, supprimer")
    }
}

extension Session {
    /// Le fichier d'origine s'ouvre dans son application (Aperçu, Word…).
    @MainActor func openOriginal() {
        guard let d = document else { return }
        if let loc = DocFiles.locate(d) {
            NSWorkspace.shared.open(loc.url)
        } else if d.isPDF, FileManager.default.fileExists(atPath: DocFiles.copyURL(id).path) {
            NSWorkspace.shared.open(DocFiles.copyURL(id))
        }
    }
}
