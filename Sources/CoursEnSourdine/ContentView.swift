import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var controller: SessionController

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
        } detail: {
            switch state.route ?? .new {
            case .new: NewSessionView()
            case .browser: BrowserView()
            case .live: LiveView()
            case .session(let id): SessionDetailView(id: id).id(id)
            }
        }
        .onChange(of: controller.phase) { _, phase in
            // Une transcription démarre : on la montre (sauf dans le navigateur, qui a sa propre barre)
            if case .preparing = phase, state.route != .browser { state.route = .live }
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var controller: SessionController

    struct FolderGroup: Identifiable {
        let name: String
        let sessions: [Session]
        var id: String { name }
    }

    private var groups: [FolderGroup] {
        let q = state.search.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        func norm(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        var list = library.sessions.filter {
            q.isEmpty || norm($0.title).contains(q) || norm($0.folder).contains(q) || $0.segments.contains { norm($0.text).contains(q) }
        }
        switch state.sort {
        case .recent: list.sort { $0.created > $1.created }
        case .oldest: list.sort { $0.created < $1.created }
        case .title: list.sort { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .longest: list.sort { $0.duration > $1.duration }
        }
        let folders = Dictionary(grouping: list, by: \.folder)
        let names = folders.keys.sorted { a, b in
            if a.isEmpty { return false }
            if b.isEmpty { return true }
            return a.localizedCompare(b) == .orderedAscending
        }
        return names.map { FolderGroup(name: $0.isEmpty ? "Sans dossier" : $0, sessions: folders[$0] ?? []) }
    }

    var body: some View {
        List(selection: $state.route) {
            Section("Transcrire") {
                Label("Nouvelle transcription", systemImage: "plus.circle").tag(Route.new)
                Label("Navigateur", systemImage: "safari").tag(Route.browser)
                if controller.isActive {
                    Label {
                        Text("En cours")
                    } icon: {
                        Image(systemName: "waveform").foregroundStyle(.orange).symbolEffect(.variableColor.iterative, isActive: controller.phase == .running)
                    }
                    .tag(Route.live)
                }
            }
            ForEach(groups) { g in
                Section(g.name) {
                    ForEach(g.sessions) { s in
                        SessionRow(session: s).tag(Route.session(s.id))
                    }
                }
            }
            if library.sessions.isEmpty {
                Section("Bibliothèque") {
                    Text("Tes transcriptions apparaîtront ici.").foregroundStyle(.secondary).font(.callout)
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $state.search, placement: .sidebar, prompt: "Rechercher")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Trier", selection: $state.sort) {
                        ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Trier", systemImage: "arrow.up.arrow.down")
                }
            }
        }
    }
}

struct SessionRow: View {
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(session.title).lineLimit(1)
                if session.status == .running {
                    Text("en cours").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            Text("\(Fmt.day.string(from: session.created)) · \(Fmt.long(session.duration))")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

/// Champ « Dossier » avec la liste des dossiers existants.
struct FolderField: View {
    @Binding var folder: String
    @EnvironmentObject var library: LibraryStore
    var body: some View {
        HStack(spacing: 4) {
            TextField("Dossier (ex. Droit des sociétés)", text: $folder)
            if !library.folders.isEmpty {
                Menu {
                    ForEach(library.folders, id: \.self) { f in Button(f) { folder = f } }
                    Divider()
                    Button("Sans dossier") { folder = "" }
                } label: {
                    Image(systemName: "folder")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
    }
}
