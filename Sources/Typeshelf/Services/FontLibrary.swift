import AppKit
import CoreText
import Foundation
import Observation

/// A family found in ~/Library/Fonts.
struct InstalledFamily: Identifiable, Hashable {
    let family: String

    /// Font family names in the wild vary in case and stray whitespace; compare them normalized.
    func matches(_ name: String) -> Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(family) == .orderedSame
    }
    let files: [URL]
    let styles: [String]
    let source: FontSource
    let installedAt: Date?
    var id: String { family }

    /// The face to preview the family with: Regular if there is one. Reads the files.
    func previewDescriptor() -> CTFontDescriptor? {
        let faces = files.flatMap { FontLoader.descriptors(from: $0) }.filter {
            matches((CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String) ?? "")
        }
        return faces.first {
            (CTFontDescriptorCopyAttribute($0, kCTFontStyleNameAttribute) as? String) == "Regular"
        } ?? faces.first
    }
}

extension FontItem {
    /// An installed family as a local font, for adding to a project.
    init(installed family: InstalledFamily) {
        self.init(source: .other, key: family.family, name: family.family)
        styleCount = family.styles.count
    }
}

/// Installs fonts into ~/Library/Fonts (so they stay active without this app running),
/// remembers which ones it installed, and removes them.
@MainActor
@Observable
final class FontLibrary {
    struct Record: Codable, Identifiable {
        let id: String          // FontItem.id
        let name: String
        let source: FontSource
        var files: [String]     // absolute paths
        let installedAt: Date
    }

    private(set) var records: [String: Record] = [:]
    private(set) var installed: [InstalledFamily] = []
    private(set) var systemFamilies: Set<String> = []
    private(set) var busy: Set<String> = []
    private(set) var scanning = false
    var lastError: String?

    private let manifestURL: URL
    let fontsDirectory: URL
    private let activationScope: CTFontManagerScope

    /// The defaults are the real locations. Tests and harnesses pass temporary ones, plus
    /// `.process` scope so restored fonts aren't activated for the whole login session.
    init(manifestURL: URL = Paths.support.appendingPathComponent("installed.json"),
         fontsDirectory: URL = Paths.fonts,
         activationScope: CTFontManagerScope = .session) {
        self.manifestURL = manifestURL
        self.fontsDirectory = fontsDirectory
        self.activationScope = activationScope
        if let data = try? Data(contentsOf: manifestURL),
           let list = try? JSONDecoder().decode([Record].self, from: data) {
            records = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
        pruneMissingFiles()
        refreshSystemFamilies()
    }

    // MARK: State

    enum ItemState { case notInstalled, working, installed, onSystem }

    func state(of item: FontItem) -> ItemState {
        if busy.contains(item.id) { return .working }
        if records[item.id] != nil { return .installed }
        if item.source == .google || item.source == .fontshare,
           systemFamilies.contains(item.name.lowercased()) { return .onSystem }
        return .notInstalled
    }

    var installedCount: Int { installed.count }

    func installedFamily(named name: String) -> InstalledFamily? {
        installed.first { $0.matches(name) }
    }

    func refreshSystemFamilies() {
        systemFamilies = Set(NSFontManager.shared.availableFontFamilies.map { $0.lowercased() })
    }

    // MARK: Install

    func install(_ item: FontItem, preferStatic: Bool) async {
        do {
            try await installOrThrow(item, preferStatic: preferStatic)
        } catch {
            lastError = "Couldn’t install \(item.name): \(error.localizedDescription)"
        }
    }

    /// Downloads and installs `item`, throwing instead of setting `lastError`. Pass
    /// `rescan: false` when installing several in a row and call `rescan()` once at the end.
    func installOrThrow(_ item: FontItem, preferStatic: Bool, rescan shouldRescan: Bool = true) async throws {
        guard !busy.contains(item.id) else { return }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        let fm = FileManager.default
        let staging = Paths.caches.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try fm.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: staging) }

            let sources: [URL]
            switch item.source {
            case .google:
                sources = try await GoogleFonts.download(family: item.key, preferStatic: preferStatic, into: staging)
            case .dafont:
                sources = try await Dafont.fetchPackage(key: item.key).fontFiles
            case .fontshare:
                sources = try await Fontshare.download(slug: item.key, into: staging)
            case .other:
                sources = []
            }

            let previous = Set(records[item.id]?.files ?? [])
            var placed: [String] = []
            for src in sources {
                let dest = uniqueDestination(for: src.lastPathComponent, replacing: previous)
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.copyItem(at: src, to: dest)
                placed.append(dest.path)
            }
            // Remove leftovers from an older install of the same family.
            for old in previous where !placed.contains(old) { try? fm.removeItem(atPath: old) }

            records[item.id] = Record(id: item.id, name: item.name, source: item.source, files: placed, installedAt: Date())
            save()
            // Activate immediately for apps that are already running; the files in ~/Library/Fonts
            // are picked up automatically on every login regardless.
            CTFontManagerRegisterFontURLs(placed.map { URL(fileURLWithPath: $0) } as CFArray, activationScope, true, nil)
            if shouldRescan { await rescan() }
        }
    }

    private func uniqueDestination(for filename: String, replacing ours: Set<String>) -> URL {
        let fm = FileManager.default
        var dest = fontsDirectory.appendingPathComponent(filename)
        let stem = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        var n = 2
        while fm.fileExists(atPath: dest.path), !ours.contains(dest.path) {
            dest = fontsDirectory.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        return dest
    }

    // MARK: Restore from a backup

    /// Copies font files (from an unpacked backup) into the fonts folder the same way `install`
    /// does, except that nothing is ever replaced: a name that's taken gets a numbered name.
    /// With a `record` source the files are added to the manifest under `id`, so they show up
    /// as that source; otherwise they show up as Other, like any font Typeshelf didn't install.
    /// Returns the paths that were written.
    @discardableResult
    func restore(files: [URL], id: String, name: String, record source: FontSource?,
                 rescan shouldRescan: Bool = true) async throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)
        var placed: [String] = []
        var failure: Error?
        for src in files {
            let dest = uniqueDestination(for: src.lastPathComponent, replacing: [])
            do {
                try fm.copyItem(at: src, to: dest)   // fails rather than overwrites if dest exists
                placed.append(dest.path)
            } catch {
                failure = error
                break
            }
        }
        // Record whatever was copied even if a later file failed, so nothing is left untracked.
        if let source, !placed.isEmpty {
            let existing = records[id]
            records[id] = Record(id: id, name: existing?.name ?? name, source: source,
                                 files: (existing?.files ?? []) + placed, installedAt: existing?.installedAt ?? Date())
            save()
        }
        if !placed.isEmpty {
            CTFontManagerRegisterFontURLs(placed.map { URL(fileURLWithPath: $0) } as CFArray, activationScope, true, nil)
        }
        if shouldRescan { await rescan() }
        if let failure { throw failure }
        return placed
    }

    // MARK: Remove

    func remove(item: FontItem) async {
        guard let record = records[item.id] else { return }
        await removeFiles(record.files.map { URL(fileURLWithPath: $0) })
    }

    func remove(families: [InstalledFamily]) async {
        await removeFiles(families.flatMap(\.files))
    }

    /// Moves files to the Trash (recoverable) and updates the manifest.
    private func removeFiles(_ urls: [URL]) async {
        let fm = FileManager.default
        var failed: [String] = []
        let unique = Array(Set(urls))
        CTFontManagerUnregisterFontURLs(unique as CFArray, activationScope, nil)
        for url in unique where fm.fileExists(atPath: url.path) {
            do { try fm.trashItem(at: url, resultingItemURL: nil) }
            catch { failed.append(url.lastPathComponent) }
        }
        let removed = Set(unique.map(\.path))
        for (id, var rec) in records {
            rec.files.removeAll { removed.contains($0) && !fm.fileExists(atPath: $0) }
            records[id] = rec.files.isEmpty ? nil : rec
        }
        save()
        if !failed.isEmpty { lastError = "Couldn’t remove: \(failed.joined(separator: ", "))" }
        await rescan()
    }

    // MARK: Scan ~/Library/Fonts

    func rescan() async {
        scanning = true
        let owners: [String: Record] = records.values.reduce(into: [:]) { acc, rec in
            for f in rec.files { acc[f] = rec }
        }
        let dir = fontsDirectory
        let result = await Task.detached(priority: .userInitiated) { Self.scan(dir, owners: owners) }.value
        installed = result
        scanning = false
        refreshSystemFamilies()
    }

    /// Groups the font files in `directory` into families (by normalized family name), tagging each
    /// with the source recorded in `owners` (file path → manifest record), or `.other`.
    nonisolated static func scan(_ directory: URL, owners: [String: Record]) -> [InstalledFamily] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                    options: [.skipsHiddenFiles]) else { return [] }
        struct Acc { var name = ""; var files: [URL] = []; var styles: [String] = []; var source: FontSource = .other; var date: Date? }
        var families: [String: Acc] = [:]
        for case let url as URL in e where Paths.fontExtensions.contains(url.pathExtension.lowercased()) {
            let descs = FontLoader.descriptors(from: url)
            let owner = owners[url.path]
            for d in descs {
                let family = ((CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute) as? String)
                    ?? url.deletingPathExtension().lastPathComponent).trimmingCharacters(in: .whitespacesAndNewlines)
                let style = (CTFontDescriptorCopyAttribute(d, kCTFontStyleNameAttribute) as? String) ?? "Regular"
                let key = family.lowercased()
                var acc = families[key, default: Acc(name: family)]
                if !acc.files.contains(url) { acc.files.append(url) }
                if !acc.styles.contains(style) { acc.styles.append(style) }
                if let owner { acc.source = owner.source; acc.date = owner.installedAt }
                families[key] = acc
            }
        }
        return families.values.map { InstalledFamily(family: $0.name, files: $0.files, styles: $0.styles,
                                                     source: $0.source, installedAt: $0.date) }
            .sorted { $0.family.localizedCaseInsensitiveCompare($1.family) == .orderedAscending }
    }

    // MARK: Persistence

    private func pruneMissingFiles() {
        let fm = FileManager.default
        var changed = false
        for (id, var rec) in records {
            let kept = rec.files.filter { fm.fileExists(atPath: $0) }
            if kept.count != rec.files.count {
                changed = true
                rec.files = kept
                records[id] = kept.isEmpty ? nil : rec
            }
        }
        if changed { save() }
    }

    private func save() {
        let list = records.values.sorted { $0.installedAt < $1.installedAt }
        if let data = try? JSONEncoder().encode(list) { try? data.write(to: manifestURL, options: .atomic) }
    }
}
