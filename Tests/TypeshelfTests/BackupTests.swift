import Foundation
import Testing
@testable import Typeshelf

private let date = Date(timeIntervalSince1970: 1_800_000_000)

private func entry(_ source: String, _ key: String, family: String? = nil) -> Backup.Entry {
    Backup.Entry(id: "\(source):\(key)", source: source, key: key, family: family ?? key)
}

private func manifest(_ entries: [Backup.Entry]) -> Backup.Manifest {
    Backup.Manifest(appVersion: "test", createdAt: date, entries: entries)
}

private let emptyEnv = Backup.Environment(installedIDs: [], familyNames: [String]())

/// A format 1 manifest, which listed files.
private let formatOne = """
{"format":"typeshelf-backup","version":1,"appVersion":"1","createdAt":"2027-01-15T08:00:00Z","includesFiles":true,
 "entries":[{"id":"dafont:a","source":"dafont","key":"a","family":"A",
             "files":[{"name":"A.ttf","archivePath":"files/A.ttf","size":3}]}]}
"""

@Suite struct BackupFormatTests {
    @Test func manifestRoundTrip() throws {
        let m = manifest([entry("google", "Inter"), entry("other", "Helvetica Custom")])
        let decoded = try Backup.decode(Backup.encode(m))
        #expect(decoded == m)
        let json = try #require(String(data: Backup.encode(m), encoding: .utf8))
        #expect(json.contains(#""format" : "typeshelf-backup""#))
        #expect(json.contains(#""version" : 2"#))
    }

    @Test func unknownKeysAndSourcesDecode() throws {
        let json = """
        {"format":"typeshelf-backup","version":2,"appVersion":"9","createdAt":"2027-01-15T08:00:00Z",
         "futureField":[1,2],
         "entries":[{"id":"futuresource:x","source":"futuresource","key":"x","family":"X","extra":true}]}
        """
        let m = try Backup.decode(Data(json.utf8))
        #expect(m.entries.first?.knownSource == nil)
    }

    @Test func formatOneStillDecodes() throws {
        let m = try Backup.decode(Data(formatOne.utf8))
        #expect(m.entries == [entry("dafont", "a", family: "A")])
    }

    @Test func rejectsNewerVersionEvenIfBodyChanged() {
        let json = #"{"format":"typeshelf-backup","version":3,"somethingElse":true}"#
        #expect(throws: Backup.ValidationError.newerVersion(3)) { try Backup.decode(Data(json.utf8)) }
    }

    @Test func rejectsWrongFormat() throws {
        var m = manifest([])
        m.format = "nope"
        let data = try Backup.encode(m)
        #expect(throws: Backup.ValidationError.notABackup) { try Backup.decode(data) }
        #expect(throws: Backup.ValidationError.notABackup) { try Backup.decode(Data("[]".utf8)) }
    }

    @Test func rejectsMismatchedID() throws {
        var e = entry("google", "A")
        e.id = "dafont:A"
        let data = try Backup.encode(manifest([e]))
        #expect(throws: Backup.ValidationError.badEntry("dafont:A")) { try Backup.decode(data) }
    }
}

@Suite struct BackupExportTests {
    @Test func listsFamiliesSortedWithoutFiles() throws {
        let inputs = [
            Backup.ExportInput(source: "google", key: "Zed", family: "Zed", styles: ["Regular"]),
            Backup.ExportInput(source: "dafont", key: "pixel", family: "Pixel"),
            Backup.ExportInput(source: "google", key: "abel", family: "abel"),
        ]
        let m = Backup.makeManifest(inputs, appVersion: "t", date: date)
        #expect(m.entries.map(\.id) == ["dafont:pixel", "google:abel", "google:Zed"])
        #expect(m.entries.map(\.styles) == [nil, nil, ["Regular"]])
        let json = try #require(String(data: Backup.encode(m), encoding: .utf8))
        #expect(!json.contains("files"))
    }
}

@Suite struct BackupPlanTests {
    @Test func downloadsFromEverySource() {
        #expect(Backup.action(for: entry("google", "A"), environment: emptyEnv) == .download(.google))
        #expect(Backup.action(for: entry("dafont", "a"), environment: emptyEnv) == .download(.dafont))
        #expect(Backup.action(for: entry("fontshare", "satoshi"), environment: emptyEnv) == .download(.fontshare))
    }

    @Test(arguments: ["other", "futuresource"])
    func otherAndUnknownSourcesAreUnavailable(_ source: String) {
        guard case .unavailable = Backup.action(for: entry(source, "A"), environment: emptyEnv) else {
            Issue.record("expected unavailable"); return
        }
    }

    @Test func alreadyInstalledByIDOrNormalizedName() {
        let byID = Backup.Environment(installedIDs: ["google:A"], familyNames: [String]())
        #expect(Backup.action(for: entry("google", "A"), environment: byID) == .alreadyInstalled)
        let byName = Backup.Environment(installedIDs: [], familyNames: ["  georgia "])
        #expect(Backup.action(for: entry("other", "Georgia "), environment: byName) == .alreadyInstalled)
    }

    @Test func planSelectsOnlyRestorable() {
        let env = Backup.Environment(installedIDs: ["google:B"], familyNames: [String]())
        let items = Backup.plan(manifest([entry("google", "A"), entry("google", "B"), entry("other", "C")]),
                                environment: env)
        #expect(items.map(\.selected) == [true, false, false])
    }
}

@Suite struct BackupFileTests {
    @Test func writesPlainJSONAndReadsItBack() async throws {
        let tmp = try TempDir()
        let m = manifest([entry("google", "A")])
        let url = tmp.file("backup.typeshelf")
        try BackupFile.write(m, to: url)
        #expect(try Data(contentsOf: url) == Backup.encode(m))
        #expect(try await BackupFile.read(url) == m)
    }

    @Test func readsTheListFromAFormatOneZip() async throws {
        let tmp = try TempDir()
        let content = tmp.file("content")
        try FileManager.default.createDirectory(at: content.appendingPathComponent("files"),
                                                withIntermediateDirectories: true)
        try Data(formatOne.utf8).write(to: content.appendingPathComponent("backup.json"))
        try Data("aaa".utf8).write(to: content.appendingPathComponent("files/A.ttf"))
        let zip = tmp.file("old.typeshelf")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--norsrc", "--noextattr", content.path, zip.path]
        try p.run()
        p.waitUntilExit()
        #expect(try await BackupFile.read(zip).entries.map(\.id) == ["dafont:a"])
    }

    @Test func rejectsAZipWithoutAList() async throws {
        let tmp = try TempDir()
        let url = tmp.file("bad.typeshelf")
        try Data("PK not really".utf8).write(to: url)
        await #expect(throws: Backup.ValidationError.notABackup) { try await BackupFile.read(url) }
    }
}
