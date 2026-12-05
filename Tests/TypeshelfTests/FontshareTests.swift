import Foundation
import Testing
@testable import Typeshelf

@Suite struct FontshareTests {
    /// Trimmed shape of `GET api.fontshare.com/v2/fonts` (only the fields the app reads, plus one it ignores).
    static let page = #"""
    {
      "has_more": false,
      "fonts": [
        {
          "name": "Satoshi ", "slug": "satoshi", "category": "Sans, ", "license_type": "itf_ffl",
          "inserted_at": "2021-03-01", "views": 900, "views_recent": 10, "story": "  A modernist sans.\n",
          "display_publisher_as_designer": false,
          "publisher": { "name": "Indian Type Foundry" },
          "designers": [ { "name": "Deni Anggara" } ],
          "font_tags": [ { "name": "Geometric" }, { "name": " " } ],
          "unused_field": 42,
          "styles": [
            { "id": "s-var", "file": "//cdn.fontshare.com/wf/VAR", "is_variable": true, "is_italic": false,
              "weight": { "weight": 300 } },
            { "id": "s-700i", "file": "//cdn.fontshare.com/wf/BI", "is_italic": true,
              "weight": { "label": "Bold Italic", "weight": 700 } },
            { "id": "s-400", "file": "//cdn.fontshare.com/wf/R", "default": true, "weight": { "weight": 400 } },
            { "id": "s-nofile", "file": "", "weight": { "weight": 900 } }
          ]
        },
        {
          "name": "Kihim", "slug": "kihim", "category": "Display", "license_type": "sil_ofl",
          "views": 50, "views_recent": 500, "display_publisher_as_designer": true,
          "publisher": { "name": "ITF" }, "designers": [ { "name": "Someone" } ],
          "styles": []
        }
      ]
    }
    """#

    func items() throws -> [FontItem] {
        Fontshare.items(from: try Fontshare.decodePage(Data(Self.page.utf8)).fonts)
    }

    @Test func parsesCatalogPage() throws {
        let page = try Fontshare.decodePage(Data(Self.page.utf8))
        #expect(page.fonts.map(\.slug) == ["satoshi", "kihim"])
        #expect(page.has_more == false)
    }

    @Test func mapsFamiliesToItems() throws {
        let list = try items()
        let satoshi = try #require(list.first)
        #expect(satoshi.id == "fontshare:satoshi")
        #expect(satoshi.name == "Satoshi")
        #expect(satoshi.category == "Sans")
        #expect(satoshi.author == "Deni Anggara")
        #expect(satoshi.license == "ITF Free Font License")
        #expect(satoshi.summary == "A modernist sans.")
        #expect(satoshi.tags == ["Geometric"])
        #expect(satoshi.styleCount == 2) // the variable style and the one without a file don't count
        #expect(list[1].author == "ITF") // publisher shown as designer
        #expect(list[1].license == "SIL Open Font License")
    }

    @Test func ranksPopularityAndTrending() throws {
        let list = try items()
        #expect(list.map(\.popularity) == [1, 2])
        #expect(list.map(\.trending) == [2, 1])
    }

    @Test func sortsStylesStaticUprightFirst() throws {
        let styles = try #require(items().first).fontshareStyles
        #expect(styles.map(\.id) == ["s-400", "s-700i", "s-var"])
        #expect(styles.map(\.name) == ["Regular", "Bold Italic", "Variable"])
        #expect(Fontshare.previewStyle(styles)?.id == "s-400")
        #expect(styles[0].previewURL?.absoluteString == "https://cdn.fontshare.com/wf/R.woff")
    }

    @Test func licenseNames() {
        #expect(Fontshare.licenseName(nil) == nil)
        #expect(Fontshare.licenseName("some_new_license") == "SOME NEW LICENSE")
        #expect(Fontshare.license(named: "SIL Open Font License") != nil)
    }

    @Test func safeComponentStripsPathCharacters() {
        #expect(Fontshare.safeComponent("../../etc") == "______etc")
        #expect(Fontshare.safeComponent("general-sans") == "general-sans")
        #expect(Fontshare.safeComponent("") == "_")
    }

    @Test func installableFilesPreferStaticOTFAndSkipWebAndJunk() {
        let zip = [
            "Satoshi_Complete/Fonts/OTF/Satoshi-Regular.otf",
            "Satoshi_Complete/Fonts/OTF/Satoshi-Bold.otf",
            "Satoshi_Complete/Fonts/TTF/Satoshi-Regular.ttf",
            "Satoshi_Complete/Fonts/TTF/Satoshi-Variable.ttf",
            "Satoshi_Complete/Fonts/WEB/fonts/Satoshi-Light.ttf",
            "__MACOSX/Satoshi_Complete/Fonts/OTF/._Satoshi-Regular.otf",
            "Satoshi_Complete/License/FFL.txt",
        ]
        #expect(Fontshare.installableFiles(zip) == [
            "Satoshi_Complete/Fonts/OTF/Satoshi-Bold.otf",
            "Satoshi_Complete/Fonts/OTF/Satoshi-Regular.otf",
        ])
    }

    @Test func installableFilesFallBackToVariableThenWeb() {
        #expect(Fontshare.installableFiles(["F/TTF/X-Variable.ttf", "F/TTF/X-VariableItalic.ttf"])
            == ["F/TTF/X-Variable.ttf", "F/TTF/X-VariableItalic.ttf"])
        #expect(Fontshare.installableFiles(["F/WEB/X-Regular.ttf"]) == ["F/WEB/X-Regular.ttf"])
    }
}

@Suite struct FontshareTraitsTests {
    func style(_ weight: Int, italic: Bool = false, variable: Bool = false) -> FontshareStyle {
        FontshareStyle(id: "\(weight)\(italic)\(variable)", name: "", weight: weight, italic: italic,
                       variable: variable, isDefault: false, file: "//cdn/x")
    }

    @Test func mapsCategoriesToKinds() {
        func kinds(_ c: [String]) -> Set<FontKind> {
            FontTraits.fontshare(name: "X", categories: c, styles: [], tags: []).kinds
        }
        #expect(kinds(["Sans", "Display"]) == [.sans, .display])
        #expect(kinds(["Slab"]) == [.slab, .serif])
        #expect(kinds(["Script"]) == [.handwriting])
        #expect(kinds(["Handwritten"]) == [.handwriting])
        #expect(kinds(["Serif", "Blackletter"]) == [.serif, .display])
        #expect(kinds([""]) == [])
    }

    @Test func monospaceComesFromTagsOrName() {
        #expect(FontTraits.fontshare(name: "RX100", categories: ["Sans"], styles: [], tags: ["Monospaced"]).kinds.contains(.monospace))
        #expect(FontTraits.fontshare(name: "Azeret Mono", categories: ["Sans"], styles: [], tags: []).kinds.contains(.monospace))
        // "Code" alone is too vague (Fontshare tags proportional fonts with it too), and "Monolith" isn't "Mono".
        #expect(!FontTraits.fontshare(name: "Recia", categories: ["Serif"], styles: [], tags: ["Code"]).kinds.contains(.monospace))
        #expect(!FontTraits.fontshare(name: "Monolith", categories: ["Display"], styles: [], tags: []).kinds.contains(.monospace))
    }

    @Test func stylesGiveWeightsItalicsAndVariable() {
        let t = FontTraits.fontshare(name: "Satoshi", categories: ["Sans"],
                                     styles: [style(300), style(900, italic: true), style(300, variable: true)], tags: [])
        #expect(t.minWeight == 300 && t.maxWeight == 900)
        #expect(t.hasItalic && t.isVariable)
        #expect(!t.canBeCondensed && !t.canBeExpanded)
        #expect(FontTraits.fontshare(name: "X", categories: [], styles: [], tags: ["Tight"]).canBeCondensed)
        #expect(FontTraits.fontshare(name: "Clash Grotesk Wide", categories: [], styles: [], tags: []).canBeExpanded)
    }

    @Test func catalogItemsGetTraits() throws {
        let items = Fontshare.items(from: try Fontshare.decodePage(Data(FontshareTests.page.utf8)).fonts)
        let satoshi = try #require(items.first)
        #expect(satoshi.traits.kinds == [.sans])
        #expect(satoshi.traits.maxWeight == 700 && satoshi.traits.hasItalic && satoshi.traits.isVariable)
        #expect(items[1].traits.kinds == [.display])
    }
}

@Suite @MainActor struct FontshareBrowserTests {
    func makeBrowser() throws -> FontshareBrowser {
        let b = FontshareBrowser()
        b.setCatalog(Fontshare.items(from: try Fontshare.decodePage(Data(FontshareTests.page.utf8)).fonts))
        return b
    }

    @Test func filtersByKindAndStyle() throws {
        let b = try makeBrowser()
        #expect(b.results.count == 2)
        b.filter.kinds = [.display]
        #expect(b.results.map(\.name) == ["Kihim"])
        b.filter = FontFilter(italics: true)
        #expect(b.results.map(\.name) == ["Satoshi"])
    }

    @Test func applyingAPlanSetsFilterQueryAndSort() throws {
        let b = try makeBrowser()
        var plan = SearchPlan()
        plan.filter.kinds = [.sans]
        plan.nameQuery = "sat"
        plan.sort = .name
        b.apply(plan)
        #expect(b.filter.kinds == [.sans])
        #expect(b.query == "sat" && b.sort == .name)
        #expect(b.interpretation == plan)
        #expect(b.results.map(\.name) == ["Satoshi"])
    }
}
