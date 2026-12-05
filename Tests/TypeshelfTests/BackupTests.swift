import Foundation
import Testing
@testable import Typeshelf

private let date = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ source: String, _ key: String, family: String? = nil, files: [Backup.File] = []) -> Backup.Entry {
    Backup.Entry(id: "\(source):\(key)", source: source, key: key, family: family ?? key, files: files)
}

private func manifest(_ entries: [Backup.Entry], includesFiles: Bool = true) -> Backup.Manifest {
    Backup.Manifest(appVersion: "test", createdAt: date, includesFiles: includesFiles, entries: entries)
}

private let emptyEnv = Backup.Environment(installedIDs: [], familyNames: [String]())

@Suite struct BackupFormatTests {
    @Test func manifestRoundTrip() throws {
        let m = manifest([entry("google", "Inter", files: [.init(name: "Inter.ttf", archivePath: "files/Inter.ttf", size: 10)]),
                          entry("other", "Helvetica Custom", files: [.init(name: "HC.otf")])])
        let decoded = try Backup.decode(Backup.encode(m))
        #expect(decoded == m)
        let json = try #require(String(data: Backup.encode(m), encoding: .utf8))
        #expect(json.contains(#""format" : "typeshelf-backup""#))
        #expect(json.contains(#""version" : 1"#))
    }

    @Test func unknownKeysAndSourcesDecode() throws {
        let json = """
        {"format":"typeshelf-backup","version":1,"appVersion":"9","createdAt":"2027-01-15T08:00:00Z",
         "includesFiles":false,"futureField":[1,2],
         "entries":[{"id":"futuresource:x","source":"futuresource","key":"x","family":"X","files":[],"extra":true}]}
        """
        let m = try Backup.decode(Data(json.utf8))
        #expect(m.entries.first?.knownSource == nil)
    }

    @Test func rejectsNewerVersionEvenIfBodyChanged() {
        let json = #"{"format":"typeshelf-backup","version":2,"somethingElse":true}"#
        #expect(throws: Backup.ValidationError.newerVersion(2)) { try Backup.decode(Data(json.utf8)) }
    }

    @Test func rejectsWrongFormat() throws {
        var m = manifest([])
        m.format = "nope"
        let data = try Backup.encode(m)
        #expect(throws: Backup.ValidationError.notABackup) { try Backup.decode(data) }
        #expect(throws: Backup.ValidationError.notABackup) { try Backup.decode(Data("[]".utf8)) }
    }

    @Test(arguments: ["../evil.ttf", "a/b.ttf", "a\\b.ttf", ".hidden.ttf", "evil.sh", "", " x.ttf"])
    func rejectsUnsafeFileNames(_ name: String) throws {
        let data = try Backup.encode(manifest([entry("google", "A", files: [.init(name: name)])]))
        #expect(throws: Backup.ValidationError.self) { try Backup.decode(data) }
    }

    @Test(arguments: ["files/../../evil.ttf", "/etc/ok.ttf", "other/ok.ttf", "files/sub/ok.ttf", "ok.ttf"])
    func rejectsUnsafeArchivePaths(_ path: String) throws {
        let data = try Backup.encode(manifest([entry("google", "A", files: [.init(name: "ok.ttf", archivePath: path)])]))
        #expect(throws: Backup.ValidationError.unsafePath(path)) { try Backup.decode(data) }
    }

    @Test func rejectsMismatchedID() throws {
        var e = entry("google", "A")
        e.id = "dafont:A"
        let data = try Backup.encode(manifest([e]))
        #expect(throws: Backup.ValidationError.badEntry("dafont:A")) { try Backup.decode(data) }
    }

    @Test func uniqueNameIsCaseInsensitive() {
        #expect(Backup.uniqueName("A.ttf", taken: []) == "A.ttf")
        #expect(Backup.uniqueName("A.ttf", taken: ["a.ttf", "a 2.ttf"]) == "A 3.ttf")
    }
}

@Suite struct BackupExportPlanTests {
    @Test func sharedFilesStoredOnceAndMissingFilesListedOnly() {
        let shared = URL(fileURLWithPath: "/x/Shared.ttc")
        let other = URL(fileURLWithPath: "/y/Shared.ttc")   // same name, different folder
        let missing = URL(fileURLWithPath: "/x/Gone.ttf")
        let inputs = [
            Backup.ExportInput(id: "other:A", source: "other", key: "A", family: "A", styles: [],
                               files: [shared, missing], sizes: [shared: 100]),
            Backup.ExportInput(id: "other:B", source: "other", key: "B", family: "B", styles: [],
                               files: [shared, other], sizes: [shared: 100, other: 5]),
        ]
        let plan = Backup.makeExportPlan(inputs, includeFiles: true, appVersion: "t", date: date)
        #expect(plan.payload.count == 2)
        #expect(plan.payloadBytes == 105)
        #expect(Set(plan.payload.keys) == ["files/Shared.ttc", "files/Shared 2.ttc"])
        let a = plan.manifest.entries[0]
        #expect(a.files.map(\.archivePath) == ["files/Shared.ttc", nil])

        let listOnly = Backup.makeExportPlan(inputs, includeFiles: false, appVersion: "t", date: date)
        #expect(listOnly.payload.isEmpty)
        #expect(listOnly.manifest.entries.flatMap(\.files).allSatisfy { $0.archivePath == nil })
    }
}

@Suite struct BackupPlanTests {
    let withFile = Backup.File(name: "A.ttf", archivePath: "files/A.ttf")

    @Test func prefersIncludedFiles() {
        let e = entry("google", "A", files: [withFile])
        #expect(Backup.action(for: e, archiveFiles: ["files/A.ttf"], environment: emptyEnv) == .installFiles([withFile]))
    }

    @Test func downloadsWhenFilesMissing() {
        let e = entry("google", "A", files: [withFile, .init(name: "B.ttf", archivePath: "files/B.ttf")])
        #expect(Backup.action(for: e, archiveFiles: ["files/A.ttf"], environment: emptyEnv) == .download(.google))
        #expect(Backup.action(for: entry("fontshare", "satoshi"), archiveFiles: [], environment: emptyEnv) == .download(.fontshare))
    }

    @Test func otherAndUnknownSources() {
        let partial = entry("other", "A", files: [withFile, .init(name: "B.ttf")])
        #expect(Backup.action(for: partial, archiveFiles: ["files/A.ttf"], environment: emptyEnv) == .installFiles([withFile]))
        guard case .unavailable = Backup.action(for: entry("other", "A", files: [.init(name: "A.ttf")]),
                                                archiveFiles: [], environment: emptyEnv) else {
            Issue.record("expected unavailable"); return
        }
        let future = entry("futuresource", "x", files: [withFile])
        #expect(Backup.action(for: future, archiveFiles: ["files/A.ttf"], environment: emptyEnv) == .installFiles([withFile]))
        guard case .unavailable = Backup.action(for: entry("futuresource", "x"), archiveFiles: [], environment: emptyEnv) else {
            Issue.record("expected unavailable"); return
        }
    }

    @Test func alreadyInstalledByIDOrNormalizedName() {
        let byID = Backup.Environment(installedIDs: ["google:A"], familyNames: [String]())
        #expect(Backup.action(for: entry("google", "A"), archiveFiles: [], environment: byID) == .alreadyInstalled)
        let byName = Backup.Environment(installedIDs: [], familyNames: ["  georgia "])
        #expect(Backup.action(for: entry("other", "Georgia ", files: [withFile]), archiveFiles: ["files/A.ttf"],
                              environment: byName) == .alreadyInstalled)
    }

    @Test func planSelectsOnlyRestorable() {
        let env = Backup.Environment(installedIDs: ["google:B"], familyNames: [String]())
        let items = Backup.plan(manifest([entry("google", "A"), entry("google", "B"), entry("other", "C")]),
                                archiveFiles: [], environment: env)
        #expect(items.map(\.selected) == [true, false, false])
    }
}

@Suite struct BackupRestoreTests {
    @Test @MainActor func archiveRoundTripIntoEmptyLibrary() async throws {
        let tmp = try TempDir()
        let fm = FileManager.default
        let oldFonts = tmp.file("old")
        try fm.createDirectory(at: oldFonts, withIntermediateDirectories: true)
        let a = oldFonts.appendingPathComponent("A.ttf"), b = oldFonts.appendingPathComponent("B.otf")
        try Data("aaa".utf8).write(to: a)
        try Data("bb".utf8).write(to: b)
        let inputs = [
            Backup.ExportInput(id: "google:A", source: "google", key: "A", family: "A", styles: [], files: [a], sizes: [a: 3]),
            Backup.ExportInput(id: "other:B", source: "other", key: "B", family: "B", styles: [], files: [b], sizes: [b: 2]),
        ]
        let plan = Backup.makeExportPlan(inputs, includeFiles: true, appVersion: "t", date: date)
        let archive = tmp.file("backup.typeshelf")
        try await BackupArchive.write(plan, to: archive, workIn: tmp.url)
        let loaded = try await BackupArchive.read(archive, workIn: tmp.url)
        #expect(loaded.manifest == plan.manifest)
        #expect(loaded.availableFiles == ["files/A.ttf", "files/B.otf"])

        // An unrelated file already uses one of the names: it must survive untouched.
        let newFonts = tmp.file("new")
        try fm.createDirectory(at: newFonts, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: newFonts.appendingPathComponent("A.ttf"))
        let library = FontLibrary(manifestURL: tmp.file("installed.json"), fontsDirectory: newFonts,
                                  activationScope: .process)

        let model = BackupModel()
        let items = Backup.plan(loaded.manifest, archiveFiles: loaded.availableFiles, environment: emptyEnv)
        model.importSession = .init(fileName: "x", loaded: loaded, items: items)
        await model.restore(library: library, preferStatic: false)

        #expect(model.importSession?.phase == .finished)
        #expect(try Data(contentsOf: newFonts.appendingPathComponent("A.ttf")) == Data("mine".utf8))
        #expect(try Data(contentsOf: newFonts.appendingPathComponent("A 2.ttf")) == Data("aaa".utf8))
        #expect(fm.fileExists(atPath: newFonts.appendingPathComponent("B.otf").path))
        #expect(library.records["google:A"]?.files == [newFonts.appendingPathComponent("A 2.ttf").path])
        #expect(library.records["google:A"]?.source == .google)
        #expect(library.records["other:B"] == nil)   // Other fonts stay out of the manifest
        model.closeImport()
    }

    @Test func readsBareJSONAndSkipsSymlinks() async throws {
        let tmp = try TempDir()
        let fm = FileManager.default
        let m = manifest([entry("google", "A", files: [.init(name: "link.ttf", archivePath: "files/link.ttf"),
                                                       .init(name: "ok.ttf", archivePath: "files/ok.ttf")])])
        let json = tmp.file("backup.json")
        try Backup.encode(m).write(to: json)
        let bare = try await BackupArchive.read(json, workIn: tmp.url)
        #expect(bare.manifest == m && bare.workDirectory == nil && bare.availableFiles.isEmpty)

        let content = tmp.file("content")
        try fm.createDirectory(at: content.appendingPathComponent("files"), withIntermediateDirectories: true)
        try Backup.encode(m).write(to: content.appendingPathComponent("backup.json"))
        try fm.createSymbolicLink(atPath: content.appendingPathComponent("files/link.ttf").path, withDestinationPath: "/etc/hosts")
        try Data("x".utf8).write(to: content.appendingPathComponent("files/ok.ttf"))
        let zip = tmp.file("evil.typeshelf")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", content.path, zip.path]   // enclosing folder, like a Finder zip
        try p.run()
        p.waitUntilExit()
        let loaded = try await BackupArchive.read(zip, workIn: tmp.url)
        #expect(loaded.availableFiles == ["files/ok.ttf"])
    }
}
