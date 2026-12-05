import Foundation

/// Backup format for moving installed fonts to another Mac.
///
/// A `.typeshelf` file is the `Backup.Manifest` below as JSON. It lists font families and never
/// carries font files: they're downloaded again from their source on import. That keeps backups
/// small, and no one's font gets passed around in them.
///
/// Format 1 was a zip holding `backup.json` and, optionally, the font files. `BackupFile` still
/// reads its list.
///
/// Everything in this namespace is pure, so encoding, validation and restore planning can be
/// tested without touching the file system or the network.
enum Backup {
    static let format = "typeshelf-backup"
    /// Bump only for changes older apps can't read. Adding optional fields doesn't need a bump,
    /// because unknown keys are ignored when decoding.
    static let currentVersion = 2
    static let fileExtension = "typeshelf"
    /// The manifest's name inside a format 1 zip.
    static let manifestName = "backup.json"

    struct Manifest: Codable, Equatable, Sendable {
        var format: String = Backup.format
        var version: Int = Backup.currentVersion
        var appVersion: String
        var createdAt: Date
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

        var knownSource: FontSource? { FontSource(rawValue: source) }
    }

    enum ValidationError: LocalizedError, Equatable {
        case notABackup
        case newerVersion(Int)
        case badEntry(String)

        var errorDescription: String? {
            switch self {
            case .notABackup: "This file isn’t a Typeshelf backup."
            case let .newerVersion(v): "This backup was made by a newer version of Typeshelf (format \(v)). Update Typeshelf to restore it."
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
        }
    }

    // MARK: Export

    /// One family to back up, gathered from the library.
    struct ExportInput: Sendable {
        var source: String
        var key: String
        var family: String
        var styles: [String] = []
    }

    static func makeManifest(_ inputs: [ExportInput], appVersion: String, date: Date) -> Manifest {
        let entries = inputs.sorted { ($0.source, $0.family.lowercased()) < ($1.source, $1.family.lowercased()) }
            .map { Entry(id: "\($0.source):\($0.key)", source: $0.source, key: $0.key, family: $0.family,
                         styles: $0.styles.isEmpty ? nil : $0.styles) }
        return Manifest(appVersion: appVersion, createdAt: date, entries: entries)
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
        /// Download the family again from its source.
        case download(FontSource)
        case unavailable(String)

        var isRestorable: Bool {
            switch self {
            case .download: true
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

    /// Decides, per entry, whether to skip it or download it again.
    static func plan(_ manifest: Manifest, environment env: Environment) -> [PlanItem] {
        manifest.entries.map { entry in
            let action = action(for: entry, environment: env)
            return PlanItem(entry: entry, action: action, selected: action.isRestorable)
        }
    }

    static func action(for entry: Entry, environment env: Environment) -> Action {
        if env.installedIDs.contains(entry.id) || env.familyNames.contains(normalize(entry.family)) {
            return .alreadyInstalled
        }
        guard let source = entry.knownSource else {
            return .unavailable("Comes from a source this version of Typeshelf doesn’t support (\(entry.source)).")
        }
        guard isDownloadable(source) else {
            return .unavailable("Wasn’t installed by Typeshelf, so it can’t be downloaded. Copy it over yourself.")
        }
        return .download(source)
    }
}

// MARK: - File I/O

/// Reads and writes `.typeshelf` files. Not pure: uses the file system, and `/usr/bin/unzip`
/// for format 1 zips.
enum BackupFile {
    static func write(_ manifest: Backup.Manifest, to destination: URL) throws {
        // The save panel already asked whether to replace an existing file.
        try Backup.encode(manifest).write(to: destination, options: .atomic)
    }

    /// Reads and validates a backup.
    static func read(_ url: URL) async throws -> Backup.Manifest {
        let handle = try FileHandle(forReadingFrom: url)
        let magic = try handle.read(upToCount: 2) ?? Data()
        try? handle.close()
        let isZip = magic == Data("PK".utf8)
        return try Backup.decode(isZip ? manifestInZip(url) : Data(contentsOf: url))
    }

    /// Reads just the list out of a format 1 zip; any font files in it are left alone.
    private static func manifestInZip(_ url: URL) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, Backup.manifestName]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Backup.ValidationError.notABackup }
        return data
    }
}
