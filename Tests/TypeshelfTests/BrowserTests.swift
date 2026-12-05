import Foundation
import Testing
@testable import Typeshelf

@Suite @MainActor struct GoogleBrowserTests {
    func makeBrowser() -> GoogleBrowser {
        let browser = GoogleBrowser()
        browser.setCatalog([
            .google("Roboto", category: "Sans Serif", author: "Christian Robertson", popularity: 1, trending: 50, dateAdded: "2013-01-09"),
            .google("Lora", category: "Serif", author: "Cyreal", popularity: 3, trending: 2, dateAdded: "2011-11-01"),
            .google("inter", category: "Sans Serif", author: "Rasmus Andersson", popularity: 2, trending: 1, dateAdded: "2020-05-01"),
            .google("Caveat", category: "Handwriting", author: "Impallari Type", popularity: 10, trending: 30, dateAdded: "2015-04-14"),
            .google("Roboto", category: "Sans Serif", popularity: 99), // duplicate id: the first one wins in byID
        ])
        return browser
    }

    @Test func byIDKeepsFirstDuplicate() {
        let b = makeBrowser()
        #expect(b.all.count == 5)
        #expect(b.byID.count == 4)
        #expect(b.byID["google:Roboto"]?.popularity == 1)
    }

    @Test func sortsByPopularityByDefault() {
        let b = makeBrowser()
        #expect(b.sort == .popular)
        #expect(b.results.map(\.popularity) == [1, 2, 3, 10, 99])
    }

    @Test func sortsByTrendingNewestAndName() {
        let b = makeBrowser()
        b.sort = .trending
        #expect(b.results.prefix(4).map(\.name) == ["inter", "Lora", "Caveat", "Roboto"])
        b.sort = .newest
        #expect(b.results.prefix(4).map(\.name) == ["inter", "Caveat", "Roboto", "Lora"])
        b.sort = .name
        #expect(b.results.map(\.name) == ["Caveat", "inter", "Lora", "Roboto", "Roboto"])
    }

    @Test func filtersByKind() {
        let b = makeBrowser()
        b.filter.kinds = [.serif]
        #expect(b.results.map(\.name) == ["Lora"])
        b.filter.kinds = [.sans]
        #expect(Set(b.results.map(\.name)) == ["Roboto", "inter"])
        b.filter.kinds = [.serif, .handwriting] // kinds are OR-ed
        #expect(Set(b.results.map(\.name)) == ["Lora", "Caveat"])
        b.filter = FontFilter()
        #expect(b.results.count == 5)
    }

    @Test func searchesNameAndAuthorCaseInsensitively() {
        let b = makeBrowser()
        b.query = "  INTER "
        #expect(b.results.map(\.name) == ["inter"])
        b.query = "impallari"
        #expect(b.results.map(\.name) == ["Caveat"])
        b.query = "ro"
        b.sort = .name
        // Both Roboto entries match by name; no other name or author contains "ro".
        #expect(b.results.map(\.name) == ["Roboto", "Roboto"])
        b.query = "zzz"
        #expect(b.results.isEmpty)
    }

    @Test func combinesFilterAndQuery() {
        let b = makeBrowser()
        b.filter.kinds = [.sans]
        b.query = "andersson"
        #expect(b.results.map(\.name) == ["inter"])
    }
}

@Suite @MainActor struct DafontBrowserTests {
    static func item(_ key: String) -> FontItem { FontItem(source: .dafont, key: key, name: key.capitalized) }

    @Test func pagesAndDeduplicates() async {
        let b = DafontBrowser()
        var requested: [Int] = []
        b.fetchPage = { _, page in
            requested.append(page)
            switch page {
            case 1: return Dafont.Page(items: [Self.item("a"), Self.item("b")], lastPage: 3)
            case 2: return Dafont.Page(items: [Self.item("b"), Self.item("c")], lastPage: 3)
            default: return Dafont.Page(items: [], lastPage: 1)
            }
        }
        await b.loadIfNeeded()
        #expect(b.items.map(\.key) == ["a", "b"])
        #expect(b.page == 1 && b.lastPage == 3 && b.hasMore)
        #expect(b.state == .loaded)

        await b.loadMore()
        #expect(b.items.map(\.key) == ["a", "b", "c"])
        #expect(Set(b.byID.keys) == ["dafont:a", "dafont:b", "dafont:c"])

        // An empty page ends paging even if the site claimed more.
        await b.loadMore()
        #expect(b.page == 3 && b.lastPage == 3 && !b.hasMore)
        await b.loadMore()
        #expect(requested == [1, 2, 3])
    }

    @Test func loadIfNeededOnlyLoadsOnce() async {
        let b = DafontBrowser()
        var calls = 0
        b.fetchPage = { _, _ in calls += 1; return Dafont.Page(items: [Self.item("a")], lastPage: 5) }
        await b.loadIfNeeded()
        await b.loadIfNeeded()
        #expect(calls == 1)
    }

    @Test func reportsFailure() async {
        struct Boom: LocalizedError { var errorDescription: String? { "boom" } }
        let b = DafontBrowser()
        b.fetchPage = { _, _ in throw Boom() }
        await b.loadMore()
        #expect(b.state == .failed("boom"))
        #expect(b.items.isEmpty)
        #expect(b.page == 0)
    }

    @Test func dropsResultsFromStaleGeneration() async {
        let b = DafontBrowser()
        let (entered, enteredCont) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseCont) = AsyncStream.makeStream(of: Void.self)
        var seen: [(DafontListing, Int)] = []
        b.fetchPage = { listing, page in
            seen.append((listing, page))
            if listing == .topToday {
                enteredCont.yield()
                for await _ in release { break }
                return Dafont.Page(items: [Self.item("stale")], lastPage: 9)
            }
            return Dafont.Page(items: [Self.item("fresh")], lastPage: 2)
        }

        let slow = Task { await b.loadMore() }
        for await _ in entered { break }
        #expect(b.state == .loading)

        // Switching listings bumps the generation and loads the new one right away.
        await b.show(.newest)
        #expect(b.items.map(\.key) == ["fresh"])

        // The old request finishes late; its result must be ignored.
        releaseCont.yield()
        await slow.value
        #expect(b.items.map(\.key) == ["fresh"])
        #expect(b.page == 1 && b.lastPage == 2)
        #expect(b.state == .loaded)
        #expect(b.byID["dafont:stale"] == nil)
        #expect(seen.map(\.0) == [.topToday, .newest])
    }

    @Test func staleFailureIsIgnored() async {
        struct Boom: Error {}
        let b = DafontBrowser()
        let (entered, enteredCont) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseCont) = AsyncStream.makeStream(of: Void.self)
        b.fetchPage = { listing, _ in
            if listing == .topToday {
                enteredCont.yield()
                for await _ in release { break }
                throw Boom()
            }
            return Dafont.Page(items: [Self.item("ok")], lastPage: 1)
        }
        let slow = Task { await b.loadMore() }
        for await _ in entered { break }
        await b.show(.search("ok"))
        releaseCont.yield()
        await slow.value
        #expect(b.state == .loaded)
        #expect(b.items.map(\.key) == ["ok"])
    }
}
