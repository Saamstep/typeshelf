import Foundation
import Observation

enum SidebarSection: Hashable {
    case google, dafont, fontshare, installed
    case project(UUID)
}

/// The name alert that's waiting for the user.
enum ProjectPrompt: Equatable {
    case new(adding: [FontItem])
    case rename(UUID)
}

enum GoogleSort: String, CaseIterable, Identifiable {
    case popular, trending, newest, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .popular: "Most Popular"
        case .trending: "Trending"
        case .newest: "Newest"
        case .name: "Name"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var section: SidebarSection? = .google {
        didSet { if oldValue != section { selectedID = nil; selectedInstalled = [] } }
    }
    /// A `FontItem.id` in the browse sections; a `ProjectEntry.id` on a project board.
    var selectedID: String?
    var selectedInstalled: Set<String> = []

    var previewText: String = UserDefaults.standard.string(forKey: "previewText") ?? "" {
        didSet { UserDefaults.standard.set(previewText, forKey: "previewText") }
    }
    var previewSize: Double = {
        let v = UserDefaults.standard.double(forKey: "previewSize")
        return v == 0 ? 36 : v
    }() {
        didSet { UserDefaults.standard.set(previewSize, forKey: "previewSize") }
    }

    let library = FontLibrary()
    let google = GoogleBrowser()
    let dafont = DafontBrowser()
    let fontshare = FontshareBrowser()
    let backup = BackupModel()
    let projects = ProjectStore()

    var projectPrompt: ProjectPrompt?
    var projectPromptName = ""

    func text(for item: FontItem) -> String {
        let t = previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? item.name : String(t.prefix(120))
    }

    var selectedItem: FontItem? {
        guard let id = selectedID else { return nil }
        switch section {
        case .google: return google.byID[id]
        case .dafont: return dafont.byID[id]
        case .fontshare: return fontshare.byID[id]
        case let .project(projectID):
            let entry = projects.project(projectID)?.entries.first { $0.id.uuidString == id }
            return entry.map { liveItem(for: $0.font) }
        case .installed, nil: return nil
        }
    }

    /// The item from a loaded catalog if there is one, otherwise the copy saved with the project.
    func liveItem(for font: ProjectFont) -> FontItem {
        let live: FontItem? = switch font.source {
        case .google: google.byID[font.id]
        case .dafont: dafont.byID[font.id]
        case .fontshare: fontshare.byID[font.id]
        case .other: nil
        }
        return live ?? font.item
    }

    // MARK: Projects

    func promptNewProject(adding items: [FontItem] = []) {
        projectPromptName = FontProject.uniqueName("", existing: projects.all.map(\.name))
        projectPrompt = .new(adding: items)
    }

    func promptRenameProject(_ id: UUID) {
        guard let project = projects.project(id) else { return }
        projectPromptName = project.name
        projectPrompt = .rename(id)
    }

    func confirmProjectPrompt(_ prompt: ProjectPrompt) {
        switch prompt {
        case let .new(items):
            let id = projects.create(named: projectPromptName, adding: items)
            // Adding a font while browsing shouldn't pull the user away from the list.
            if items.isEmpty { section = .project(id) }
        case let .rename(id):
            projects.rename(id, to: projectPromptName)
        }
        projectPrompt = nil
    }

    func deleteProject(_ id: UUID) {
        if section == .project(id) { section = .google }
        projects.delete(id)
    }
}

@MainActor
@Observable
final class GoogleBrowser {
    private(set) var all: [FontItem] = []
    private(set) var byID: [String: FontItem] = [:]
    private(set) var state: LoadState = .idle
    var query = ""
    var filter = FontFilter()
    /// The last natural-language interpretation, shown under the filter bar until dismissed.
    var interpretation: SearchPlan?
    var sort: GoogleSort = .popular

    var results: [FontItem] {
        var list = all
        if !filter.isEmpty { list = list.filter(filter.matches) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(q) || ($0.author?.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        switch sort {
        case .popular: list.sort { $0.popularity < $1.popularity }
        case .trending: list.sort { $0.trending < $1.trending }
        case .newest: list.sort { $0.dateAdded > $1.dateAdded }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return list
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await load()
    }

    func load(force: Bool = false) async {
        state = .loading
        do {
            setCatalog(try await GoogleFonts.catalog(forceRefresh: force))
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func setCatalog(_ items: [FontItem]) {
        all = items
        byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
}

@MainActor
@Observable
final class DafontBrowser {
    private(set) var items: [FontItem] = []
    private(set) var byID: [String: FontItem] = [:]
    private(set) var state: LoadState = .idle
    private(set) var page = 0
    private(set) var lastPage = 1
    var listing: DafontListing = .topToday
    var query = ""
    /// The last natural-language interpretation, shown under the filter bar until dismissed.
    var interpretation: SearchPlan?
    private var generation = 0

    /// Loads one listing page. Replaceable so tests can run without the network.
    @ObservationIgnored
    var fetchPage: (DafontListing, Int) async throws -> Dafont.Page = { listing, page in
        // Dafont renders preview images server-side from a template; we fetch with a fixed
        // sample and swap the text per-row later, so changing preview text doesn't reload lists.
        try await Dafont.fetch(listing, page: page, previewText: "Preview")
    }

    var hasMore: Bool { page < lastPage }

    func show(_ listing: DafontListing) async {
        self.listing = listing
        await reload()
    }

    func reload() async {
        generation += 1
        items = []
        byID = [:]
        page = 0
        lastPage = 1
        state = .idle
        await loadMore()
    }

    func loadIfNeeded() async {
        if items.isEmpty, state == .idle { await loadMore() }
    }

    func loadMore() async {
        guard state != .loading, hasMore else { return }
        let gen = generation
        state = .loading
        do {
            let result = try await fetchPage(listing, page + 1)
            guard gen == generation else { return }
            page += 1
            lastPage = max(result.lastPage, page)
            let fresh = result.items.filter { byID[$0.id] == nil }
            items += fresh
            for i in fresh { byID[i.id] = i }
            if result.items.isEmpty { lastPage = page }
            state = .loaded
        } catch {
            guard gen == generation else { return }
            state = .failed(error.localizedDescription)
        }
    }
}

/// Fontshare's catalog is ~100 families, so like Google it's loaded whole and filtered locally.
@MainActor
@Observable
final class FontshareBrowser {
    private(set) var all: [FontItem] = []
    private(set) var byID: [String: FontItem] = [:]
    private(set) var state: LoadState = .idle
    var query = ""
    var filter = FontFilter()
    /// The last natural-language interpretation, shown under the filter bar until dismissed.
    var interpretation: SearchPlan?
    var sort: GoogleSort = .popular

    var results: [FontItem] {
        var list = all
        if !filter.isEmpty { list = list.filter(filter.matches) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.name.localizedCaseInsensitiveContains(q)
                    || ($0.author?.localizedCaseInsensitiveContains(q) ?? false)
                    || $0.tags.contains { $0.localizedCaseInsensitiveContains(q) }
            }
        }
        switch sort {
        case .popular: list.sort { $0.popularity < $1.popularity }
        case .trending: list.sort { $0.trending < $1.trending }
        case .newest: list.sort { $0.dateAdded > $1.dateAdded }
        case .name: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return list
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await load()
    }

    func load(force: Bool = false) async {
        state = .loading
        do {
            setCatalog(try await Fontshare.catalog(forceRefresh: force))
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Replaces the catalog. Also lets tests supply fixtures without the network.
    func setCatalog(_ items: [FontItem]) {
        all = items
        byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
