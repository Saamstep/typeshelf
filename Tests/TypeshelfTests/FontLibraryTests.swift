import Foundation
import Testing
@testable import Typeshelf

@Suite struct ManifestTests {
    @Test func recordRoundTrip() throws {
        let records = [
            FontLibrary.Record(id: "google:Roboto", name: "Roboto", source: .google,
                               files: ["/tmp/a/Roboto.ttf", "/tmp/a/Roboto-Italic.ttf"],
                               installedAt: Date(timeIntervalSinceReferenceDate: 700_000_000)),
            FontLibrary.Record(id: "dafont:pixel_grotesk", name: "Pixel Grotesk", source: .dafont,
                               files: ["/tmp/a/Pixel.otf"], installedAt: Date(timeIntervalSinceReferenceDate: 1)),
        ]
        let data = try JSONEncoder().encode(records)
        let decoded = try JSONDecoder().decode([FontLibrary.Record].self, from: data)
        #expect(decoded.map(\.id) == records.map(\.id))
        #expect(decoded.map(\.name) == records.map(\.name))
        #expect(decoded.map(\.source) == records.map(\.source))
        #expect(decoded.map(\.files) == records.map(\.files))
        #expect(decoded.map(\.installedAt) == records.map(\.installedAt))

        // The source is stored as its raw value, which the manifest format depends on.
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains(#""source":"google""#))
        #expect(json.contains(#""source":"dafont""#))
    }

    @Test @MainActor func loadsManifestAndPrunesMissingFiles() throws {
        let tmp = try TempDir()
        let fonts = tmp.file("Fonts")
        try FileManager.default.createDirectory(at: fonts, withIntermediateDirectories: true)
        let kept = fonts.appendingPathComponent("Kept.ttf")
        try Data("x".utf8).write(to: kept)
        let missing = fonts.appendingPathComponent("Missing.ttf").path

        let manifest = tmp.file("installed.json")
        let records = [
            FontLibrary.Record(id: "google:Kept", name: "Kept", source: .google, files: [kept.path, missing],
                               installedAt: Date(timeIntervalSinceReferenceDate: 10)),
            FontLibrary.Record(id: "dafont:gone", name: "Gone", source: .dafont, files: [missing],
                               installedAt: Date(timeIntervalSinceReferenceDate: 20)),
        ]
        try JSONEncoder().encode(records).write(to: manifest)

        let library = FontLibrary(manifestURL: manifest, fontsDirectory: fonts)
        #expect(Set(library.records.keys) == ["google:Kept"])
        #expect(library.records["google:Kept"]?.files == [kept.path])

        // The pruned manifest was written back to the injected location.
        let saved = try JSONDecoder().decode([FontLibrary.Record].self, from: Data(contentsOf: manifest))
        #expect(saved.map(\.id) == ["google:Kept"])
        #expect(saved.first?.files == [kept.path])

        let item = FontItem(source: .google, key: "Kept", name: "Kept")
        #expect(library.state(of: item) == .installed)
    }

    @Test @MainActor func missingManifestStartsEmpty() throws {
        let tmp = try TempDir()
        let library = FontLibrary(manifestURL: tmp.file("installed.json"), fontsDirectory: tmp.file("Fonts"))
        #expect(library.records.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tmp.file("installed.json").path))
    }
}

/// Uses copies of two core macOS fonts, so CoreText reads real family names.
@Suite struct ScanTests {
    static let geneva = URL(fileURLWithPath: "/System/Library/Fonts/Geneva.ttf")
    static let monaco = URL(fileURLWithPath: "/System/Library/Fonts/Monaco.ttf")
    static let available = FileManager.default.fileExists(atPath: geneva.path)
        && FileManager.default.fileExists(atPath: monaco.path)

    @Test(.enabled(if: available, "needs Geneva.ttf and Monaco.ttf"))
    func groupsFilesByFamilyAndTagsSource() throws {
        let tmp = try TempDir()
        let fm = FileManager.default
        try fm.createDirectory(at: tmp.file("Sub"), withIntermediateDirectories: true)
        try fm.copyItem(at: Self.geneva, to: tmp.file("Geneva.ttf"))
        try fm.copyItem(at: Self.geneva, to: tmp.file("Sub/Geneva Copy.ttf"))
        try fm.copyItem(at: Self.monaco, to: tmp.file("monaco.ttf"))
        try Data("not a font".utf8).write(to: tmp.file("notes.txt"))
        try fm.copyItem(at: Self.monaco, to: tmp.file(".Hidden.ttf"))

        // Paths as the enumerator reports them (temp dirs can sit behind a /private symlink).
        let monacoPath = try #require(fm.enumerator(at: tmp.url, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.first { $0.lastPathComponent == "monaco.ttf" }).path
        let date = Date(timeIntervalSinceReferenceDate: 42)
        let owner = FontLibrary.Record(id: "google:Monaco", name: "Monaco", source: .google,
                                       files: [monacoPath], installedAt: date)

        let families = FontLibrary.scan(tmp.url, owners: [monacoPath: owner])
        #expect(families.map(\.family) == ["Geneva", "Monaco"])

        let geneva = families[0]
        #expect(geneva.source == .other)
        #expect(geneva.installedAt == nil)
        #expect(Set(geneva.files.map(\.lastPathComponent)) == ["Geneva.ttf", "Geneva Copy.ttf"])
        #expect(geneva.styles == ["Regular"])
        #expect(geneva.matches("geneva "))

        let monaco = families[1]
        #expect(monaco.source == .google)
        #expect(monaco.installedAt == date)
        #expect(monaco.files.map(\.lastPathComponent) == ["monaco.ttf"])
    }

    @Test func emptyOrMissingDirectory() throws {
        let tmp = try TempDir()
        #expect(FontLibrary.scan(tmp.url, owners: [:]).isEmpty)
        #expect(FontLibrary.scan(tmp.file("nope"), owners: [:]).isEmpty)
    }
}
