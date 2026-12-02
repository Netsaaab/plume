import SwiftUI

enum Route: Hashable {
    case new, browser, live
    case session(UUID)
}

enum SortOrder: String, CaseIterable, Identifiable {
    case recent, oldest, title, longest
    var id: String { rawValue }
    var label: String {
        switch self {
        case .recent: return "Plus récentes"
        case .oldest: return "Plus anciennes"
        case .title: return "Titre (A → Z)"
        case .longest: return "Plus longues"
        }
    }
}

@MainActor
final class AppState: ObservableObject {
    let library: LibraryStore
    let controller: SessionController
    let browser: BrowserModel
    @Published var route: Route? = .new
    @Published var search = ""
    @Published var sort: SortOrder = .recent

    init() {
        let lib = LibraryStore()
        library = lib
        controller = SessionController(library: lib)
        browser = BrowserModel()
    }
}

struct CoursApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup("Cours en sourdine") {
            ContentView()
                .environmentObject(state)
                .environmentObject(state.library)
                .environmentObject(state.controller)
                .environmentObject(state.browser)
                .frame(minWidth: 1000, minHeight: 660)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nouvelle transcription") { state.route = .new }.keyboardShortcut("n")
                Button("Navigateur") { state.route = .browser }.keyboardShortcut("b", modifiers: [.command, .shift])
            }
        }
    }
}

/// « 1:02:03 », « 45:00 », « 45 » (minutes), « 1h30 », « 90 min » → secondes
enum TimeParse {
    static func seconds(_ raw: String) -> Double? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if s.isEmpty { return nil }
        if let r = s.range(of: #"^(\d+)\s*h\s*(\d+)?\s*(?:m(?:in)?)?\s*(\d+)?"#, options: .regularExpression) {
            let nums = s[r].split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
            return (nums.first ?? 0) * 3600 + (nums.count > 1 ? nums[1] * 60 : 0) + (nums.count > 2 ? nums[2] : 0)
        }
        if s.range(of: #"^\d+\s*m"#, options: .regularExpression) != nil {
            let nums = s.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }
            return (nums.first ?? 0) * 60 + (nums.count > 1 ? nums[1] : 0)
        }
        let parts = s.split(separator: ":").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil }) else { return nil }
        let p = parts.map { $0! }
        switch p.count {
        case 1: return p[0] * 60
        case 2: return p[0] * 60 + p[1]
        default: return p[0] * 3600 + p[1] * 60 + p[2]
        }
    }
}
