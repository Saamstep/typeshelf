import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Drives backup export and restore. The format, validation and planning live in `Backup`;
/// this class gathers input from the library, shows panels and runs the restore.
@MainActor
@Observable
final class BackupModel {
    // MARK: Export state

    struct ExportSummary {
        var counts: [(source: String, families: Int)]
        var dafontFamilies: Int
        var otherFamilies: Int
        var withFiles: Backup.ExportPlan
        var listOnly: Backup.ExportPlan
        var isEmpty: Bool { withFiles.manifest.entries.isEmpty }
    }

    var exportSummary: ExportSummary?
    var exportIncludesFiles = true
    private(set) var exporting = false

    // MARK: Import state

    enum Phase: Equatable { case review, restoring, finished }

    struct Outcome: Identifiable {
        enum Result { case restored(Int), failed(String), skipped }
        let id: String
        let family: String
        let result: Result
    }

    struct ImportSession: Identifiable {
        let id = UUID()
        let fileName: String
        let loaded: BackupArchive.Loaded
        var items: [Backup.PlanItem]
        var phase: Phase = .review
        var completed = 0
        var total = 0
        var current: String?
        var outcomes: [Outcome] = []
        var cancelRequested = false

        var manifest: Backup.Manifest { loaded.manifest }
        var selectedCount: Int { items.filter { $0.selected && $0.action.isRestorable }.count }
    }

    var importSession: ImportSession?
    private(set) var loadingImport = false

    /// A message shown in an alert after export, or when reading a backup fails.
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        var revealURL: URL?
    }

    var notice: Notice?

    static let contentType = UTType(filenameExtension: Backup.fileExtension, conformingTo: .zip) ?? .zip

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    // MARK: Export

    func beginExport(library: FontLibrary) async {
        guard !exporting else { return }
        await library.rescan()
        let inputs = Self.exportInputs(library: library)
        let date = Date()
        let withFiles = Backup.makeExportPlan(inputs, includeFiles: true, appVersion: Self.appVersion, date: date)
        let listOnly = Backup.makeExportPlan(inputs, includeFiles: false, appVersion: Self.appVersion, date: date)
        let bySource = Dictionary(grouping: inputs, by: \.source)
        let counts = bySource.map { (source: $0.key, families: $0.value.count) }
            .sorted { Self.sourceOrder($0.source) < Self.sourceOrder($1.source) }
        exportSummary = ExportSummary(counts: counts,
                                      dafontFamilies: bySource[FontSource.dafont.rawValue]?.count ?? 0,
                                      otherFamilies: bySource[FontSource.other.rawValue]?.count ?? 0,
                                      withFiles: withFiles, listOnly: listOnly)
    }

    /// Asks where to save, then writes the archive. Call while the export sheet is showing.
    func export() async {
        guard let summary = exportSummary, !exporting else { return }
        let plan = exportIncludesFiles ? summary.withFiles : summary.listOnly

        let panel = NSSavePanel()
        panel.title = "Export Fonts Backup"
        panel.allowedContentTypes = [Self.contentType]
        panel.canCreateDirectories = true
        let day = plan.manifest.createdAt.formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = "Typeshelf Backup \(day).\(Backup.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        exporting = true
        defer { exporting = false }
        do {
            try await BackupArchive.write(plan, to: url)
            exportSummary = nil
            let families = plan.manifest.entries.count
            notice = Notice(title: "Backup Saved",
                            message: "\(families) famil\(families == 1 ? "y" : "ies") saved to “\(url.lastPathComponent)”. Open it in Typeshelf on your other Mac with File › Import Fonts Backup.",
                            revealURL: url)
        } catch {
            notice = Notice(title: "Couldn’t Export Backup", message: error.localizedDescription)
        }
    }

    /// Families Typeshelf installed (from the manifest) plus fonts it didn't (scanned as Other).
    static func exportInputs(library: FontLibrary) -> [Backup.ExportInput] {
        let fm = FileManager.default
        func sizes(_ urls: [URL]) -> [URL: Int] {
            var out: [URL: Int] = [:]
            for url in urls {
                if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber { out[url] = size.intValue }
            }
            return out
        }
        var inputs: [Backup.ExportInput] = []
        var owned: Set<String> = []
        for record in library.records.values {
            let files = record.files.map { URL(fileURLWithPath: $0) }
            owned.formUnion(record.files)
            let prefix = "\(record.source.rawValue):"
            let key = record.id.hasPrefix(prefix) ? String(record.id.dropFirst(prefix.count)) : record.name
            let styles = library.installed.first { $0.matches(record.name) }?.styles ?? []
            inputs.append(.init(id: "\(record.source.rawValue):\(key)", source: record.source.rawValue, key: key,
                                family: record.name, styles: styles, files: files, sizes: sizes(files)))
        }
        for family in library.installed where family.source == .other {
            let files = family.files.filter { !owned.contains($0.path) }
            guard !files.isEmpty else { continue }
            let source = FontSource.other.rawValue
            inputs.append(.init(id: "\(source):\(family.family)", source: source, key: family.family,
                                family: family.family, styles: family.styles, files: files, sizes: sizes(files)))
        }
        return inputs
    }

    private static func sourceOrder(_ raw: String) -> Int {
        FontSource(rawValue: raw).flatMap { FontSource.allCases.firstIndex(of: $0) } ?? FontSource.allCases.count
    }

    // MARK: Import

    func beginImport(library: FontLibrary) async {
        guard importSession == nil, !loadingImport else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Fonts Backup"
        panel.allowedContentTypes = [Self.contentType, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        loadingImport = true
        defer { loadingImport = false }
        do {
            let loaded = try await BackupArchive.read(url)
            await library.rescan()
            let items = Backup.plan(loaded.manifest, archiveFiles: loaded.availableFiles,
                                    environment: Self.environment(library: library))
            importSession = ImportSession(fileName: url.lastPathComponent, loaded: loaded, items: items)
        } catch {
            notice = Notice(title: "Couldn’t Open Backup", message: error.localizedDescription)
        }
    }

    static func environment(library: FontLibrary) -> Backup.Environment {
        Backup.Environment(installedIDs: Set(library.records.keys),
                           familyNames: library.installed.map(\.family) + Array(library.systemFamilies))
    }

    func setAll(_ selected: Bool) {
        guard var session = importSession, session.phase == .review else { return }
        for i in session.items.indices where session.items[i].action.isRestorable {
            session.items[i].selected = selected
        }
        importSession = session
    }

    func restore(library: FontLibrary, preferStatic: Bool) async {
        guard var session = importSession, session.phase == .review else { return }
        let chosen = session.items.filter { $0.selected && $0.action.isRestorable }
        session.phase = .restoring
        session.total = chosen.count
        session.outcomes = session.items.filter { !($0.selected && $0.action.isRestorable) }
            .map { Outcome(id: $0.id, family: $0.entry.family, result: .skipped) }
        importSession = session

        // A file shared by two families is only copied once.
        var copied: Set<String> = []
        var restored: [Outcome] = []
        for item in chosen {
            guard importSession?.cancelRequested != true else {
                restored.append(Outcome(id: item.id, family: item.entry.family, result: .skipped))
                continue
            }
            importSession?.current = item.entry.family
            let entry = item.entry
            let result: Outcome.Result
            do {
                switch item.action {
                case let .installFiles(files):
                    let paths = files.compactMap(\.archivePath).filter { !copied.contains($0) }
                    let urls = paths.compactMap { session.loaded.url(for: $0) }
                    copied.formUnion(paths)
                    let source = entry.knownSource.flatMap { Backup.isDownloadable($0) ? $0 : nil }
                    let placed = try await library.restore(files: urls, id: entry.id, name: entry.family,
                                                           record: source, rescan: false)
                    result = .restored(placed.count)
                case let .download(source):
                    let fontItem = FontItem(source: source, key: entry.key, name: entry.family)
                    try await library.installOrThrow(fontItem, preferStatic: preferStatic, rescan: false)
                    let count = library.records[entry.id]?.files.count ?? 0
                    result = count > 0 ? .restored(count) : .failed("Nothing was downloaded.")
                case .alreadyInstalled, .unavailable:
                    result = .skipped
                }
            } catch {
                result = .failed(error.localizedDescription)
            }
            restored.append(Outcome(id: item.id, family: entry.family, result: result))
            importSession?.completed += 1
        }
        await library.rescan()
        guard var finished = importSession else { return }
        finished.current = nil
        finished.outcomes = restored + finished.outcomes
        finished.phase = .finished
        importSession = finished
    }

    func cancelRestore() {
        importSession?.cancelRequested = true
    }

    /// Closes the import sheet and removes the unpacked copy of the backup.
    func closeImport() {
        guard let session = importSession, session.phase != .restoring else { return }
        if let work = session.loaded.workDirectory { try? FileManager.default.removeItem(at: work) }
        importSession = nil
    }
}
