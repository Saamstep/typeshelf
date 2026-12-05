import Foundation

/// Backup format for moving installed fonts to another Mac.
///
/// A `.typeshelf` file is a zip (written and read with `/usr/bin/ditto`) laid out as:
///
///     backup.json          the `Backup.Manifest` below
///     files/<name>         font files, only when the backup includes them
///
/// Everything in this namespace except `BackupArchive` is pure, so encoding, validation and
/// restore planning can be tested without touching the file system or the network.
enum Backup {
    static let format = "typeshelf-backup"
    /// Bump only for changes older apps can't read. Adding optional fields doesn't need a bump,
    /// because unknown keys are ignored when decoding.
    static let currentVersion = 1
    static let fileExtension = "typeshelf"
    static let manifestName = "backup.json"
    static let filesFolder = "files"

    struct Manifest: Codable, Equatable, Sendable {
        var format: String = Backup.format
        var version: Int = Backup.currentVersion
        var appVersion: String
        var createdAt: Date
        var includesFiles: Bool
        var entries: [Entry]
    }

    struct Entry: Codable, Equatable, Hashable, Identifiable, Sendable {
        /// `FontItem.id` (`google:<family>`, `dafont:<key>`), or `other:<family>` for fonts that
        /// Typeshelf didn't install.
        var id: String
        /// `FontSource.rawValue`. Stored as a string so backups from newer versions with sources
        /// this build doesn't know about still decode.
        var source: String
        /// `FontItem.key`: what's needed to download the family again.
        var key: String
        var family: String
        var styles: [String]?
        var files: [File]

        var knownSource: FontSource? { FontSource(rawValue: source) }
    }

    struct File: Codable, Equatable, Hashable, Sendable {
        /// File name as it was in ~/Library/Fonts.
        var name: String
        /// Path inside the archive (`files/<name>`), or nil when the file isn't included.
        var archivePath: String?
        var size: Int?
    }

    enum ValidationError: LocalizedError, Equatable {
        case notABackup
        case newerVersion(Int)
        case unsafePath(String)
        case badEntry(String)

        var errorDescription: String? {
            switch self {
            case .notABackup: "This file isn’t a Typeshelf backup."
            case let .newerVersion(v): "This backup was made by a newer version of Typeshelf (format \(v)). Update Typeshelf to restore it."
            case let .unsafePath(p): "The backup contains an unsafe file name (“\(p)”) and can’t be restored."
            case let .badEntry(id): "The backup has a damaged entry (“\(id)”)."
            }
        }
    }

    // MARK: Encoding

    static func encode(_ manifest: Manifest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(manifest)
    }

    /// Decodes and validates a manifest.
    static func decode(_ data: Data) throws -> Manifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Check the header on its own first so a newer format gets a helpful error even if its
        // entries no longer decode.
        struct Header: Decodable { let format: String?; let version: Int? }
        guard let header = try? decoder.decode(Header.self, from: data), header.format == format,
              let version = header.version, version >= 1 else { throw ValidationError.notABackup }
        if version > currentVersion { throw ValidationError.newerVersion(version) }
        let manifest: Manifest
        do { manifest = try decoder.decode(Manifest.self, from: data) } catch { throw ValidationError.notABackup }
        try validate(manifest)
        return manifest
    }

    static func validate(_ manifest: Manifest) throws {
        guard manifest.format == format, manifest.version >= 1 else { throw ValidationError.notABackup }
        guard manifest.version <= currentVersion else { throw ValidationError.newerVersion(manifest.version) }
        for entry in manifest.entries {
            guard !entry.source.isEmpty, !entry.key.isEmpty,
                  !entry.family.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  entry.id == "\(entry.source):\(entry.key)" else { throw ValidationError.badEntry(entry.id) }
            for file in entry.files {
                guard isSafeFileName(file.name) else { throw ValidationError.unsafePath(file.name) }
                // Archive paths are always `files/<name>`; anything else (`..`, absolute paths,
                // other folders) is rejected outright.
                if let path = file.archivePath, !isSafeArchivePath(path) { throw ValidationError.unsafePath(path) }
            }
        }
    }

    /// A bare font file name: no folders, no `..`, no hidden files, and a font extension.
    static func isSafeFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 255, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else { return false }
        return Paths.fontExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// `files/<safe name>` and nothing else.
    static func isSafeArchivePath(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == filesFolder && isSafeFileName(String(parts[1]))
    }

    static func archivePath(for name: String) -> String { "\(filesFolder)/\(name)" }

    // MARK: Export

    /// One family to back up, gathered from the library.
    struct ExportInput: Sendable {
        var id: String
        var source: String
        var key: String
        var family: String
        var styles: [String]
        var files: [URL]
        /// Sizes by path; missing files are left out of the archive.
        var sizes: [URL: Int]
    }

    struct ExportPlan: Sendable {
        var manifest: Manifest
        /// Archive path → file on disk to copy into the archive.
        var payload: [String: URL]
        /// Total size of the files in `payload`.
        var payloadBytes: Int
    }

    /// Builds the manifest and the list of files to copy. A file shared by several families
    /// (a collection, say) is stored once. Files that no longer exist (`sizes` has no value
    /// for them) are listed but not included.
    static func makeExportPlan(_ inputs: [ExportInput], includeFiles: Bool, appVersion: String, date: Date) -> ExportPlan {
        var payload: [String: URL] = [:]
        var pathFor: [URL: String] = [:]
        var taken: Set<String> = []
        var payloadBytes = 0
        var entries: [Entry] = []
        for input in inputs.sorted(by: { ($0.source, $0.family.lowercased()) < ($1.source, $1.family.lowercased()) }) {
            var files: [File] = []
            for url in input.files {
                let name = url.lastPathComponent
                guard isSafeFileName(name) else { continue }
                let size = input.sizes[url]
                var archivePath: String?
                if includeFiles, size != nil {
                    if let existing = pathFor[url] {
                        archivePath = existing
                    } else {
                        let unique = uniqueName(name, taken: taken)
                        taken.insert(unique.lowercased())
                        let path = Self.archivePath(for: unique)
                        pathFor[url] = path
                        payload[path] = url
                        payloadBytes += size ?? 0
                        archivePath = path
                    }
                }
                files.append(File(name: name, archivePath: archivePath, size: size))
            }
            entries.append(Entry(id: input.id, source: input.source, key: input.key, family: input.family,
                                 styles: input.styles.isEmpty ? nil : input.styles, files: files))
        }
        let manifest = Manifest(appVersion: appVersion, createdAt: date, includesFiles: includeFiles, entries: entries)
        return ExportPlan(manifest: manifest, payload: payload, payloadBytes: payloadBytes)
    }

    /// `Name.ttf`, then `Name 2.ttf`, `Name 3.ttf`… compared case-insensitively, like APFS.
    /// `taken` holds lowercased names.
    static func uniqueName(_ name: String, taken: Set<String>) -> String {
        guard taken.contains(name.lowercased()) else { return name }
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)"
            if !taken.contains(candidate.lowercased()) { return candidate }
            n += 1
        }
    }

    // MARK: Restore planning

    /// What's already on this Mac, for deciding what to restore.
    struct Environment: Sendable {
        /// `FontItem.id`s in Typeshelf's manifest.
        var installedIDs: Set<String>
        /// Every family name that's available (installed fonts and system fonts), normalized.
        var familyNames: Set<String>

        init(installedIDs: Set<String>, familyNames: some Sequence<String>) {
            self.installedIDs = installedIDs
            self.familyNames = Set(familyNames.map(Backup.normalize))
        }
    }

    enum Action: Equatable, Sendable {
        case alreadyInstalled
        /// Copy these files from the backup.
        case installFiles([File])
        /// Download the family again from its source.
        case download(FontSource)
        case unavailable(String)

        var isRestorable: Bool {
            switch self {
            case .installFiles, .download: true
            case .alreadyInstalled, .unavailable: false
            }
        }
    }

    struct PlanItem: Identifiable, Equatable, Sendable {
        let entry: Entry
        let action: Action
        var selected: Bool
        var id: String { entry.id }
    }

    /// Same rule as `InstalledFamily.matches(_:)`: trimmed and case-insensitive.
    static func normalize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Sources that `FontLibrary.install` can download. Anything known except `.other`.
    static func isDownloadable(_ source: FontSource) -> Bool { source != .other }

    /// Decides, per entry, whether to skip it, copy its files from the backup or download it
    /// again. `archiveFiles` is the set of archive paths that were actually found in the backup.
    /// Included files are preferred over downloading (same versions, works offline) unless some
    /// are missing and the family can be downloaded whole.
    static func plan(_ manifest: Manifest, archiveFiles: Set<String>, environment env: Environment) -> [PlanItem] {
        manifest.entries.map { entry in
            let action = action(for: entry, archiveFiles: archiveFiles, environment: env)
            return PlanItem(entry: entry, action: action, selected: action.isRestorable)
        }
    }

    static func action(for entry: Entry, archiveFiles: Set<String>, environment env: Environment) -> Action {
        if env.installedIDs.contains(entry.id) || env.familyNames.contains(normalize(entry.family)) {
            return .alreadyInstalled
        }
        let available = entry.files.filter { $0.archivePath.map(archiveFiles.contains) ?? false }
        let source = entry.knownSource
        let downloadable = source.map(isDownloadable) ?? false
        if !available.isEmpty, available.count == entry.files.count || !downloadable {
            return .installFiles(available)
        }
        if let source, downloadable { return .download(source) }
        if source == nil { return .unavailable("Comes from a source this version of Typeshelf doesn’t support (\(entry.source)).") }
        return .unavailable("Wasn’t installed by Typeshelf, and the backup doesn’t include its files.")
    }
}

// MARK: - Archive I/O

/// Reads and writes `.typeshelf` archives. Not pure: uses the file system and `/usr/bin/ditto`.
enum BackupArchive {
    struct Loaded: Sendable {
        let manifest: Backup.Manifest
        /// Where the archive was unpacked (nil for a bare `backup.json`). The caller removes it.
        let workDirectory: URL?
        /// Where the archive's `files/` folder lives.
        let root: URL?
        /// Archive paths that exist as regular files inside `root`.
        let availableFiles: Set<String>

        func url(for archivePath: String) -> URL? {
            guard availableFiles.contains(archivePath), let root else { return nil }
            return root.appendingPathComponent(archivePath)
        }
    }

    /// Writes the plan's manifest and files to `destination` as a zip.
    static func write(_ plan: Backup.ExportPlan, to destination: URL, workIn caches: URL = Paths.caches) async throws {
        let fm = FileManager.default
        let staging = caches.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        let content = staging.appendingPathComponent("content", isDirectory: true)
        try fm.createDirectory(at: content.appendingPathComponent(Backup.filesFolder), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try Backup.encode(plan.manifest).write(to: content.appendingPathComponent(Backup.manifestName))
        for (path, source) in plan.payload {
            try fm.copyItem(at: source, to: content.appendingPathComponent(path))
        }
        let zip = staging.appendingPathComponent("backup.zip")
        try await ditto(["-c", "-k", "--norsrc", "--noextattr", content.path, zip.path],
                        failure: "Couldn’t create the backup archive.")
        if fm.fileExists(atPath: destination.path) {
            // The save panel already asked whether to replace it.
            _ = try fm.replaceItemAt(destination, withItemAt: zip)
        } else {
            try fm.moveItem(at: zip, to: destination)
        }
    }

    /// Unpacks and validates a backup. Accepts a `.typeshelf` zip or a bare `backup.json`.
    static func read(_ url: URL, workIn caches: URL = Paths.caches) async throws -> Loaded {
        let fm = FileManager.default
        let handle = try FileHandle(forReadingFrom: url)
        let magic = try handle.read(upToCount: 2) ?? Data()
        try? handle.close()

        guard magic == Data("PK".utf8) else {
            let manifest = try Backup.decode(Data(contentsOf: url))
            return Loaded(manifest: manifest, workDirectory: nil, root: nil, availableFiles: [])
        }

        let work = caches.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            try await ditto(["-x", "-k", url.path, work.path], failure: "Couldn’t unpack the backup archive.")
            // Accept archives re-zipped in Finder, which adds one enclosing folder.
            var root = work
            if !isRegularFile(root.appendingPathComponent(Backup.manifestName)) {
                let subdirs = (try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil))?
                    .filter { $0.lastPathComponent != "__MACOSX" } ?? []
                guard subdirs.count == 1, isRegularFile(subdirs[0].appendingPathComponent(Backup.manifestName)) else {
                    throw Backup.ValidationError.notABackup
                }
                root = subdirs[0]
            }
            let manifest = try Backup.decode(Data(contentsOf: root.appendingPathComponent(Backup.manifestName)))
            let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            var available: Set<String> = []
            for path in manifest.entries.flatMap(\.files).compactMap(\.archivePath) where Backup.isSafeArchivePath(path) {
                let file = root.appendingPathComponent(path)
                // Only plain files that really sit inside the unpacked folder; never symlinks.
                guard isRegularFile(file),
                      file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(resolvedRoot) else { continue }
                available.insert(path)
            }
            return Loaded(manifest: manifest, workDirectory: work, root: root, availableFiles: available)
        } catch {
            try? fm.removeItem(at: work)
            throw error
        }
    }

    /// True for a regular file that isn't a symlink (`attributesOfItem` doesn't follow links).
    private static func isRegularFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }

    private static func ditto(_ arguments: [String], failure: String) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                if proc.terminationStatus == 0 { cont.resume() }
                else { cont.resume(throwing: CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: failure])) }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}
