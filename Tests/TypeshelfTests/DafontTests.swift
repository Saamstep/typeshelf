import Foundation
import Testing
@testable import Typeshelf

@Suite struct DafontParseTests {
    // MARK: Listing page (<strong> names)

    @Test func parsesListingPage() throws {
        let page = Dafont.parse(try Fixture.string("dafont-listing.html"))
        // The entry without a download link is dropped.
        #expect(page.items.map(\.key) == ["pixel_grotesk", "cafe_n", "tiny_bits"])
        #expect(page.lastPage == 37)

        let first = page.items[0]
        #expect(first.id == "dafont:pixel_grotesk")
        #expect(first.source == .dafont)
        #expect(first.name == "Pixel Grotesk")
        #expect(first.author == "Studio & Sons")
        #expect(first.pageSlug == "pixel-grotesk")
        #expect(first.webURL?.absoluteString == "https://www.dafont.com/pixel-grotesk.font")
        #expect(first.category == "Fancy › Comic")
        #expect(first.downloads == "1,234,567 downloads (1,024 yesterday)")
        #expect(first.license == "Free for personal use")
        #expect(first.styleCount == 4)
        #expect(first.previewTemplate?.absoluteString
            == "https://img.dafont.com/preview.php?text=Preview&ttf=pixel_grotesk0&ext=1&size=63&psize=l&y=53")
    }

    @Test func decodesEntitiesAndTrimsNames() throws {
        let page = Dafont.parse(try Fixture.string("dafont-listing.html"))
        let cafe = try #require(page.items.first { $0.key == "cafe_n" })
        #expect(cafe.name == "Café N'Ice")
        #expect(cafe.author == "Ana über")
        #expect(cafe.category == "Script › Handwritten")
        #expect(cafe.license == "100% Free")
        #expect(cafe.styleCount == 1)
        // Protocol-relative preview URLs get https.
        #expect(cafe.previewTemplate?.absoluteString.hasPrefix("https://img.dafont.com/preview.php?") == true)
    }

    @Test func handlesBitmapAndRelativePreview() throws {
        let page = Dafont.parse(try Fixture.string("dafont-listing.html"))
        let tiny = try #require(page.items.first { $0.key == "tiny_bits" })
        #expect(tiny.category == "Bitmap (5px)")
        #expect(tiny.pageSlug == "tiny-bits")
        #expect(tiny.license == nil)
        #expect(tiny.previewTemplate?.absoluteString == "https://www.dafont.com/img/preview/t/i/tiny_bits0.png")
    }

    // MARK: Search results (no <strong>, name followed by " by <a")

    @Test func parsesSearchResults() throws {
        let page = Dafont.parse(try Fixture.string("dafont-search.html"))
        #expect(page.items.map(\.key) == ["barcode_font", "crow_bar"])
        #expect(page.lastPage == 1)

        let barcode = page.items[0]
        // Rank prefix, highlight markup and the "NEW" badge are stripped.
        #expect(barcode.name == "Barcode Font")
        #expect(barcode.author == "Label Works")
        #expect(barcode.pageSlug == "barcode-font")
        #expect(barcode.category == "Dingbats › Bar Code")
        #expect(barcode.styleCount == 2)
        #expect(barcode.license == "Public domain / GPL / OFL")
        #expect(barcode.previewTemplate?.absoluteString
            == "https://img.dafont.com/preview_bitmap.php?text=Preview&ttf=barcode_font0&psize=l")

        #expect(page.items[1].name == "Crowbar & Co")
        #expect(page.items[1].pageSlug == "crow-bar")
    }

    @Test func emptyPage() {
        let page = Dafont.parse("<html><body>No fonts</body></html>")
        #expect(page.items.isEmpty)
        #expect(page.lastPage == 1)
    }

    // MARK: Preview URL templating

    @Test func substitutesPreviewText() throws {
        var item = FontItem(source: .dafont, key: "x", name: "X")
        item.previewTemplate = URL(string: "https://img.dafont.com/preview.php?text=Preview&ttf=x0&psize=l")
        let url = try #require(item.dafontPreviewURL(text: "Hello World & Co"))
        let comps = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(comps.host == "img.dafont.com")
        #expect(comps.path == "/preview.php")
        #expect(comps.queryItems == [
            URLQueryItem(name: "text", value: "Hello World & Co"),
            URLQueryItem(name: "ttf", value: "x0"),
            URLQueryItem(name: "psize", value: "l"),
        ])
    }

    @Test func previewWithoutTextParamReturnsTemplate() {
        var item = FontItem(source: .dafont, key: "x", name: "X")
        let template = URL(string: "https://www.dafont.com/img/preview/x/x/x0.png")!
        item.previewTemplate = template
        #expect(item.dafontPreviewURL(text: "Anything") == template)
    }

    @Test func previewWithoutTemplateIsNil() {
        let item = FontItem(source: .dafont, key: "x", name: "X")
        #expect(item.dafontPreviewURL(text: "Hi") == nil)
    }

    // MARK: Listing URLs

    @Test func listingURLs() throws {
        func query(_ listing: DafontListing) throws -> (String, [String: String]) {
            let url = listing.url(page: 3, previewText: "Hi there")
            let comps = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let items = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            return (comps.path, items)
        }
        let (path, q) = try query(.category(603, "Handwritten"))
        #expect(path == "/theme.php")
        #expect(q == ["cat": "603", "sort": "pop", "text": "Hi there", "psize": "l", "fpp": "50", "page": "3"])
        #expect(try query(.topAllTime).1["period"] == "2")
        #expect(try query(.search("bar code")).1["q"] == "bar code")
        #expect(try query(.newest).0 == "/new.php")
    }
}

@Suite struct DafontArchiveTests {
    @Test func skipsMacOSJunkAndNonFonts() {
        let subpaths = [
            "__MACOSX/._Font.ttf", "__MACOSX/Font Folder/Font.ttf", "._Font.ttf",
            "Font.ttf", "readme.txt", "preview.png", "Folder", "Folder/._Bold.otf", "Folder/Bold.otf",
        ]
        #expect(Dafont.fontSubpaths(subpaths) == ["Folder/Bold.otf", "Font.ttf"])
    }

    @Test func prefersOTFOverTTFWithSameName() {
        let subpaths = ["ttf/Wavy.ttf", "otf/Wavy.otf", "Wavy-Bold.TTF", "wavy-bold.OTF", "Other.ttf"]
        #expect(Dafont.fontSubpaths(subpaths) == ["Other.ttf", "otf/Wavy.otf", "wavy-bold.OTF"])
    }

    @Test func keepsOtherFontFormats() {
        #expect(Dafont.fontSubpaths(["b.ttc", "a.dfont", "c.otc", "d.woff"]) == ["a.dfont", "b.ttc", "c.otc"])
    }

    @Test func junkDetection() {
        #expect(Dafont.isArchiveJunk("__MACOSX/x.ttf"))
        #expect(Dafont.isArchiveJunk("sub/__macosx/x.ttf"))
        #expect(Dafont.isArchiveJunk("sub/._x.ttf"))
        #expect(!Dafont.isArchiveJunk("sub/x.ttf"))
        #expect(!Dafont.isArchiveJunk("my._font.ttf"))
    }
}
