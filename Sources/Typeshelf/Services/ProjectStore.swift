import Foundation
import Observation

/// A saved copy of the parts of a `FontItem` needed to preview, show and install the font without its
/// catalog being loaded. This matters most for Dafont, which has no catalog, only paged listings.
struct ProjectFont: Hashable, Codable, Sendable {
    var source: FontSource = .other
    var key = ""
    var name = ""
    var category = ""
    var author: String?
    var license: String?
    var styleCount: Int?
    // Google Fonts
    var variants: [String] = []
    var byteSize = 0
    // Dafont
    var pageSlug: String?
    var previewTemplate: URL?
    // Fontshare
    var fontshareStyles: [FontshareStyle] = []
    var summary: String?
    var tags: [String] = []

    /// The same as `FontItem.id`.
    var id: String { "\(source.rawValue):\(key)" }

    init(_ item: FontItem) {
        source = item.source
        key = item.key
        name = item.name
        category = item.category
        author = item.author
        license = item.license
        styleCount = item.styleCount
        variants = item.variants
        byteSize = item.byteSize
        pageSlug = item.pageSlug
        previewTemplate = item.previewTemplate
        fontshareStyles = item.fontshareStyles
        summary = item.summary
        tags = item.tags
    }

    var item: FontItem {
        var item = FontItem(source: source, key: key, name: name)
        item.category = category
        item.author = author
        item.license = license
        item.styleCount = styleCount
        item.variants = variants
        item.byteSize = byteSize
        item.pageSlug = pageSlug
        item.previewTemplate = previewTemplate
        item.fontshareStyles = fontshareStyles
        item.summary = summary
        item.tags = tags
        return item
    }

    init() {}

    // Every field is optional on disk, so adding fields later doesn't break existing files.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(FontSource.self, forKey: .source) ?? .other
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? key
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author)
        license = try c.decodeIfPresent(String.self, forKey: .license)
        styleCount = try c.decodeIfPresent(Int.self, forKey: .styleCount)
        variants = try c.decodeIfPresent([String].self, forKey: .variants) ?? []
        byteSize = try c.decodeIfPresent(Int.self, forKey: .byteSize) ?? 0
        pageSlug = try c.decodeIfPresent(String.self, forKey: .pageSlug)
        previewTemplate = try c.decodeIfPresent(URL.self, forKey: .previewTemplate)
        fontshareStyles = try c.decodeIfPresent([FontshareStyle].self, forKey: .fontshareStyles) ?? []
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

/// One card on a project board. A font can be on a board more than once, so entries have their own id.
struct ProjectEntry: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var font: ProjectFont
    /// What the user wants the font for ("Headlines", "Logo"). Empty when unlabeled.
    var purpose = ""
    var addedAt = Date()

    init(font: ProjectFont, purpose: String = "") {
        self.font = font
        self.purpose = purpose
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        font = try c.decodeIfPresent(ProjectFont.self, forKey: .font) ?? ProjectFont()
        purpose = try c.decodeIfPresent(String.self, forKey: .purpose) ?? ""
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
    }
}

/// A named collection of fonts: a mood board for choosing type.
struct FontProject: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var notes = ""
    var entries: [ProjectEntry] = []
    var createdAt = Date()

    static let defaultName = "Untitled Project"

    init(name: String, entries: [ProjectEntry] = []) {
        self.name = name
        self.entries = entries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? Self.defaultName
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        entries = try c.decodeIfPresent([ProjectEntry].self, forKey: .entries) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    /// How many different fonts are on the board (a font used for two purposes counts once).
    var fontCount: Int { Set(entries.map(\.font.id)).count }

    func contains(fontID: String) -> Bool { entries.contains { $0.font.id == fontID } }

    // MARK: Purposes

    struct PurposeGroup: Identifiable, Equatable {
        /// The normalized purpose; empty for unlabeled entries.
        let id: String
        /// The purpose as first typed; empty for unlabeled entries.
        let purpose: String
        var entries: [ProjectEntry]
    }

    /// Purposes are compared trimmed and case-insensitively.
    static func purposeKey(_ purpose: String) -> String {
        purpose.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Entries grouped by purpose, in the order each purpose first appears, with unlabeled entries last.
    func groupedByPurpose() -> [PurposeGroup] {
        var groups: [PurposeGroup] = []
        var index: [String: Int] = [:]
        for entry in entries {
            let key = Self.purposeKey(entry.purpose)
            if let i = index[key] {
                groups[i].entries.append(entry)
            } else {
                index[key] = groups.count
                groups.append(PurposeGroup(id: key,
                                           purpose: entry.purpose.trimmingCharacters(in: .whitespacesAndNewlines),
                                           entries: [entry]))
            }
        }
        return groups.filter { !$0.id.isEmpty } + groups.filter(\.id.isEmpty)
    }

    /// The distinct non-empty purposes, offered as suggestions so labels stay consistent.
    var purposes: [String] {
        groupedByPurpose().map(\.purpose).filter { !$0.isEmpty }
    }

    // MARK: Order

    /// Where `entryID` would trade places or move to, or nil if it can't move that way.
    /// With `withinPurpose`, only entries that share its purpose count as neighbors.
    func moveTarget(entryID: UUID, by offset: Int, withinPurpose: Bool) -> (from: Int, to: Int)? {
        guard offset != 0, let from = entries.firstIndex(where: { $0.id == entryID }) else { return nil }
        var candidates = Array(entries.indices)
        if withinPurpose {
            let key = Self.purposeKey(entries[from].purpose)
            candidates = candidates.filter { Self.purposeKey(entries[$0].purpose) == key }
        }
        guard let position = candidates.firstIndex(of: from),
              candidates.indices.contains(position + offset) else { return nil }
        return (from, candidates[position + offset])
    }

    // MARK: Names

    /// `name` (or "Untitled Project" if blank), numbered if another project already uses it.
    static func uniqueName(_ name: String, existing: [String]) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? defaultName : trimmed
        let taken = Set(existing.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        var candidate = base
        var n = 2
        while taken.contains(candidate.lowercased()) {
            candidate = "\(base) \(n)"
            n += 1
        }
        return candidate
    }
}

/// The user's projects, saved to `projects.json` after each change. Projects only record fonts;
/// nothing here installs or removes anything.
@MainActor
@Observable
final class ProjectStore {
    private(set) var all: [FontProject] = []
    var lastError: String?

    private let fileURL: URL

    /// The default is the real location; tests pass a temporary one.
    init(fileURL: URL = Paths.support.appendingPathComponent("projects.json")) {
        self.fileURL = fileURL
        load()
    }

    func project(_ id: UUID) -> FontProject? { all.first { $0.id == id } }

    func projects(containing fontID: String) -> [FontProject] {
        all.filter { $0.contains(fontID: fontID) }
    }

    // MARK: Projects

    @discardableResult
    func create(named name: String, adding items: [FontItem] = []) -> UUID {
        let project = FontProject(name: FontProject.uniqueName(name, existing: all.map(\.name)),
                                  entries: items.map { ProjectEntry(font: ProjectFont($0)) })
        all.append(project)
        save()
        return project.id
    }

    /// Blank names are ignored.
    func rename(_ id: UUID, to name: String) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let others = all.filter { $0.id != id }.map(\.name)
        update(id) { $0.name = FontProject.uniqueName(name, existing: others) }
    }

    func setNotes(_ notes: String, for id: UUID) {
        update(id) { $0.notes = notes }
    }

    func delete(_ id: UUID) {
        guard project(id) != nil else { return }
        all.removeAll { $0.id == id }
        save()
    }

    // MARK: Entries

    /// Always adds new entries, even for fonts that are already on the board.
    func add(_ items: [FontItem], to id: UUID) {
        update(id) { $0.entries += items.map { ProjectEntry(font: ProjectFont($0)) } }
    }

    func remove(entryID: UUID, from id: UUID) {
        update(id) { $0.entries.removeAll { $0.id == entryID } }
    }

    /// Removes every entry of a font.
    func removeAll(fontID: String, from id: UUID) {
        update(id) { $0.entries.removeAll { $0.font.id == fontID } }
    }

    func setPurpose(_ purpose: String, entryID: UUID, in id: UUID) {
        update(id) { project in
            guard let i = project.entries.firstIndex(where: { $0.id == entryID }) else { return }
            project.entries[i].purpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Moves an entry `offset` places. With `withinPurpose` (the grouped board) it trades places with a
    /// neighbor of the same purpose, so the order of the purpose headings doesn't change.
    func move(entryID: UUID, by offset: Int, in id: UUID, withinPurpose: Bool = false) {
        update(id) { project in
            guard let (from, to) = project.moveTarget(entryID: entryID, by: offset,
                                                      withinPurpose: withinPurpose) else { return }
            if withinPurpose {
                project.entries.swapAt(from, to)
            } else {
                project.entries.insert(project.entries.remove(at: from), at: to)
            }
        }
    }

    // MARK: Persistence

    private func update(_ id: UUID, _ change: (inout FontProject) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        var project = all[i]
        change(&project)
        guard project != all[i] else { return }
        all[i] = project
        save()
    }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        do {
            all = try JSONDecoder().decode([FontProject].self, from: Data(contentsOf: fileURL))
        } catch {
            // Keep the file: the next save would otherwise overwrite every project in it.
            let name = "projects-unreadable-\(UUID().uuidString.prefix(8)).json"
            let backup = fileURL.deletingLastPathComponent().appendingPathComponent(name)
            do {
                try fm.moveItem(at: fileURL, to: backup)
                lastError = "Couldn’t read your projects. The file was kept as \(backup.path)."
            } catch {
                lastError = "Couldn’t read your projects: \(error.localizedDescription)"
            }
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(all).write(to: fileURL, options: .atomic)
        } catch {
            lastError = "Couldn’t save your projects: \(error.localizedDescription)"
        }
    }
}
