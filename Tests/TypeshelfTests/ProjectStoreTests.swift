import Foundation
import Testing
@testable import Typeshelf

private func googleItem() -> FontItem {
    var item = FontItem.google("Inter", author: "Rasmus")
    item.license = "Open Font License"
    item.styleCount = 18
    item.variants = ["400", "700i"]
    item.byteSize = 12_345
    return item
}

private func dafontItem() -> FontItem {
    var item = FontItem(source: .dafont, key: "pixel_grotesk", name: "Pixel Grotesk")
    item.category = "Basic > Sans serif"
    item.author = "Jane"
    item.license = "Free for personal use"
    item.pageSlug = "pixel-grotesk"
    item.previewTemplate = URL(string: "https://img.dafont.com/preview.php?text=Preview&ttf=pixel0&size=61")
    return item
}

private func fontshareItem() -> FontItem {
    var item = FontItem(source: .fontshare, key: "satoshi", name: "Satoshi")
    item.category = "Sans"
    item.styleCount = 10
    item.fontshareStyles = [FontshareStyle(id: "1", name: "Regular", weight: 400, italic: false,
                                           variable: false, isDefault: true, file: "//cdn.fontshare.com/wf/A")]
    item.summary = "A modernist sans."
    item.tags = ["Branding", "Posters"]
    return item
}

@MainActor
@Suite struct ProjectStoreTests {
    private let temp: TempDir
    private let file: URL

    init() throws {
        temp = try TempDir()
        file = temp.file("projects.json")
    }

    private func store() -> ProjectStore { ProjectStore(fileURL: file) }

    @Test func missingFileStartsEmpty() {
        let store = store()
        #expect(store.all.isEmpty)
        #expect(store.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func savesAndReloads() throws {
        let first = store()
        let id = first.create(named: "Rebrand", adding: [googleItem(), dafontItem()])
        first.setNotes("Warm and editorial", for: id)
        let entry = try #require(first.project(id)?.entries.first)
        first.setPurpose("Headlines", entryID: entry.id, in: id)

        let second = store()
        #expect(second.all == first.all)
        #expect(second.project(id)?.notes == "Warm and editorial")
        #expect(second.project(id)?.entries.map(\.purpose) == ["Headlines", ""])
        #expect(second.lastError == nil)
    }

    @Test func unreadableFileIsKept() throws {
        try Data("not json".utf8).write(to: file)
        let store = store()
        #expect(store.all.isEmpty)
        #expect(store.lastError != nil)
        store.create(named: "New")

        let kept = try FileManager.default.contentsOfDirectory(atPath: temp.url.path)
            .filter { $0.hasPrefix("projects-unreadable-") }
        #expect(kept.count == 1)
        #expect(try String(contentsOf: temp.file(kept[0]), encoding: .utf8) == "not json")
    }

    @Test func saveFailureIsReported() throws {
        // A file where the parent directory should be makes every write fail.
        let blocker = temp.file("blocker")
        try Data().write(to: blocker)
        let store = ProjectStore(fileURL: blocker.appendingPathComponent("projects.json"))
        store.create(named: "A")
        #expect(store.lastError != nil)
    }

    @Test func addingTheSameFontTwiceMakesTwoEntries() throws {
        let store = store()
        let id = store.create(named: "A")
        store.add([googleItem()], to: id)
        store.add([googleItem()], to: id)
        let entries = try #require(store.project(id)?.entries)
        #expect(entries.count == 2)
        #expect(Set(entries.map(\.id)).count == 2)
        #expect(store.project(id)?.fontCount == 1)

        store.setPurpose("Body", entryID: entries[0].id, in: id)
        store.setPurpose("  UI  ", entryID: entries[1].id, in: id)
        #expect(store.project(id)?.entries.map(\.purpose) == ["Body", "UI"])
    }

    @Test func removeOneEntryOrEveryEntryOfAFont() throws {
        let store = store()
        let id = store.create(named: "A", adding: [googleItem(), dafontItem(), googleItem()])
        let first = try #require(store.project(id)?.entries.first)
        store.remove(entryID: first.id, from: id)
        #expect(store.project(id)?.entries.map(\.font.id) == ["dafont:pixel_grotesk", "google:Inter"])

        store.add([googleItem()], to: id)
        store.removeAll(fontID: googleItem().id, from: id)
        #expect(store.project(id)?.entries.map(\.font.id) == ["dafont:pixel_grotesk"])
    }

    @Test func projectsContainingAFont() {
        let store = store()
        let a = store.create(named: "A", adding: [googleItem()])
        store.create(named: "B", adding: [dafontItem()])
        let c = store.create(named: "C", adding: [googleItem()])
        #expect(store.projects(containing: googleItem().id).map(\.id) == [a, c])
        #expect(store.projects(containing: "google:Nope").isEmpty)
    }

    @Test func move() {
        let store = store()
        let id = store.create(named: "A", adding: [googleItem(), dafontItem(), fontshareItem()])
        var names: [String] { store.project(id)?.entries.map(\.font.name) ?? [] }
        let last = store.project(id)!.entries[2].id

        store.move(entryID: last, by: -1, in: id)
        #expect(names == ["Inter", "Satoshi", "Pixel Grotesk"])
        store.move(entryID: last, by: -1, in: id)
        #expect(names == ["Satoshi", "Inter", "Pixel Grotesk"])
        store.move(entryID: last, by: -1, in: id)   // already first
        #expect(names == ["Satoshi", "Inter", "Pixel Grotesk"])
        store.move(entryID: last, by: 1, in: id)
        #expect(names == ["Inter", "Satoshi", "Pixel Grotesk"])
    }

    @Test func moveWithinPurposeKeepsOtherEntriesInPlace() {
        let store = store()
        let id = store.create(named: "A", adding: [googleItem(), dafontItem(), fontshareItem()])
        let ids = store.project(id)!.entries.map(\.id)
        store.setPurpose("Body", entryID: ids[0], in: id)
        store.setPurpose("Logo", entryID: ids[1], in: id)
        store.setPurpose("body", entryID: ids[2], in: id)

        #expect(store.project(id)?.moveTarget(entryID: ids[1], by: -1, withinPurpose: true) == nil)
        store.move(entryID: ids[0], by: 1, in: id, withinPurpose: true)
        #expect(store.project(id)?.entries.map(\.id) == [ids[2], ids[1], ids[0]])
        #expect(store.project(id)?.groupedByPurpose().map(\.id) == ["body", "logo"])
    }

    @Test func renameIgnoresBlankNamesAndNumbersClashes() {
        let store = store()
        let a = store.create(named: "A")
        let b = store.create(named: "B")
        store.rename(a, to: "   ")
        #expect(store.project(a)?.name == "A")
        store.rename(b, to: "a")
        #expect(store.project(b)?.name == "a 2")
        store.rename(a, to: " a ")   // changing only its own case is not a clash
        #expect(store.project(a)?.name == "a")
        #expect(ProjectStore(fileURL: file).all.map(\.name) == ["a", "a 2"])
    }

    @Test func delete() {
        let store = store()
        let a = store.create(named: "A")
        let b = store.create(named: "B")
        store.delete(a)
        #expect(store.all.map(\.id) == [b])
        #expect(ProjectStore(fileURL: file).all.map(\.id) == [b])
    }

    @Test func blankNamesGetANumberedDefault() {
        let store = store()
        store.create(named: "")
        store.create(named: "  ")
        #expect(store.all.map(\.name) == ["Untitled Project", "Untitled Project 2"])
    }
}

@Suite struct ProjectModelTests {
    private func project(_ purposes: [String]) -> FontProject {
        FontProject(name: "P", entries: purposes.enumerated().map { i, purpose in
            ProjectEntry(font: ProjectFont(.google("Font \(i)")), purpose: purpose)
        })
    }

    @Test func uniqueName() {
        #expect(FontProject.uniqueName("", existing: []) == "Untitled Project")
        #expect(FontProject.uniqueName("", existing: ["untitled project"]) == "Untitled Project 2")
        #expect(FontProject.uniqueName("", existing: ["Untitled Project", "UNTITLED PROJECT 2"])
            == "Untitled Project 3")
        #expect(FontProject.uniqueName(" Brand ", existing: ["brand "]) == "Brand 2")
        #expect(FontProject.uniqueName("Brand", existing: ["Other"]) == "Brand")
    }

    @Test func groupedByPurpose() {
        let project = project(["", "Headlines", "Body", " headlines ", "  ", "BODY", "Logo"])
        let groups = project.groupedByPurpose()
        #expect(groups.map(\.purpose) == ["Headlines", "Body", "Logo", ""])
        #expect(groups.map { $0.entries.map(\.font.name) } == [
            ["Font 1", "Font 3"], ["Font 2", "Font 5"], ["Font 6"], ["Font 0", "Font 4"],
        ])
        #expect(project.purposes == ["Headlines", "Body", "Logo"])
        #expect(FontProject(name: "Empty").groupedByPurpose().isEmpty)
    }

    @Test(arguments: [googleItem(), dafontItem(), fontshareItem()])
    func projectFontRoundTrips(item: FontItem) throws {
        let data = try JSONEncoder().encode(ProjectFont(item))
        let restored = try JSONDecoder().decode(ProjectFont.self, from: data).item
        #expect(restored.id == item.id)
        #expect(restored.source == item.source)
        #expect(restored.name == item.name)
        #expect(restored.category == item.category)
        #expect(restored.author == item.author)
        #expect(restored.license == item.license)
        #expect(restored.styleCount == item.styleCount)
        #expect(restored.variants == item.variants)
        #expect(restored.byteSize == item.byteSize)
        #expect(restored.pageSlug == item.pageSlug)
        #expect(restored.previewTemplate == item.previewTemplate)
        #expect(restored.fontshareStyles == item.fontshareStyles)
        #expect(restored.summary == item.summary)
        #expect(restored.tags == item.tags)
        #expect(restored.webURL == item.webURL)
    }

    @Test func decodesWithMissingOptionalFields() throws {
        let json = """
        [{"name": "Bare"},
         {"name": "Sparse", "entries": [{"font": {"source": "google", "key": "Inter"}}]}]
        """
        let projects = try JSONDecoder().decode([FontProject].self, from: Data(json.utf8))
        #expect(projects.map(\.name) == ["Bare", "Sparse"])
        #expect(projects[0].notes.isEmpty)
        #expect(projects[0].entries.isEmpty)
        let entry = try #require(projects[1].entries.first)
        #expect(entry.purpose.isEmpty)
        #expect(entry.font.id == "google:Inter")
        #expect(entry.font.name == "Inter")
        #expect(entry.font.variants.isEmpty)
    }

    @Test func installedFamilyBecomesALocalFont() {
        let family = InstalledFamily(family: "Menlo", files: [], styles: ["Regular", "Bold"],
                                     source: .google, installedAt: nil)
        let item = FontItem(installed: family)
        #expect(item.id == "other:Menlo")
        #expect(item.name == "Menlo")
        #expect(item.styleCount == 2)
    }
}
