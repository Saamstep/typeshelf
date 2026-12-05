import Foundation
import Testing
@testable import Typeshelf

@Suite struct FontTraitsTests {
    func traits(name: String = "X", category: String = "Sans Serif", stroke: String? = nil,
                classifications: [String] = [], variants: [String] = ["400"],
                axes: [(tag: String, min: Double, max: Double)] = [],
                thickness: Int? = nil, width: Int? = nil) -> FontTraits {
        .google(name: name, category: category, stroke: stroke, classifications: classifications,
                variants: variants, axes: axes, thickness: thickness, width: width)
    }

    @Test func mapsCategoryStrokeAndClassifications() {
        #expect(traits(category: "Serif").kinds == [.serif])
        #expect(traits(category: "Display", stroke: "Slab Serif").kinds == [.display, .slab, .serif])
        #expect(traits(classifications: ["Monospace", "Symbols"]).kinds == [.sans, .monospace, .symbols])
    }

    @Test func weightsItalicsAndAxes() {
        let fixed = traits(variants: ["300", "400", "700i"])
        #expect(fixed.minWeight == 300 && fixed.maxWeight == 700)
        #expect(fixed.hasItalic && !fixed.isVariable)

        let variable = traits(axes: [("wght", 100, 900), ("wdth", 75, 100)])
        #expect(variable.minWeight == 100 && variable.maxWeight == 900)
        #expect(variable.isVariable && variable.canBeCondensed && !variable.canBeExpanded)
        #expect(traits(name: "Encode Sans Expanded").canBeExpanded)
    }
}

@Suite struct FontFilterTests {
    func item(_ name: String, kinds: Set<FontKind> = [.sans], min: Int = 400, max: Int = 400,
              italic: Bool = false, variable: Bool = false, thickness: Int? = nil, styles: Int? = nil) -> FontItem {
        var i = FontItem(source: .google, key: name, name: name)
        i.traits = FontTraits(kinds: kinds, minWeight: min, maxWeight: max, hasItalic: italic,
                              isVariable: variable, thickness: thickness)
        i.styleCount = styles
        return i
    }

    @Test func emptyFilterMatchesEverything() {
        #expect(FontFilter().isEmpty)
        #expect(FontFilter().matches(item("A", kinds: [])))
    }

    @Test func weightThresholdsUseThicknessFallback() {
        var f = FontFilter()
        f.weight = .heavy
        #expect(f.matches(item("Black", max: 900)))
        #expect(!f.matches(item("Regular")))
        // One 400 style but a thick stroke (e.g. Archivo Black) still counts as heavy.
        #expect(f.matches(item("Archivo Black", thickness: 8)))
        f.weight = .light
        #expect(f.matches(item("Thin", min: 100)))
        #expect(!f.matches(item("Regular")))
    }

    @Test func styleCountItalicsAndVariable() {
        var f = FontFilter()
        f.minStyles = 4
        #expect(!f.matches(item("Few", styles: 2)))
        #expect(f.matches(item("Many", styles: 18)))
        f = FontFilter(italics: true, variable: true)
        #expect(f.matches(item("Both", italic: true, variable: true)))
        #expect(!f.matches(item("Static", italic: true)))
    }

    @Test func facetsAreOrderedAndRemovable() {
        let f = FontFilter(kinds: [.serif, .sans], weight: .bold, italics: true)
        #expect(f.facets == [.kind(.sans), .kind(.serif), .weight(.bold), .italics])
        let g = f.removing(.kind(.sans)).removing(.weight(.bold)).removing(.italics)
        #expect(g == FontFilter(kinds: [.serif]))
    }

    @Test func relaxingDropsStyleConstraintsButNeverKinds() {
        let catalog = [item("Serif Regular", kinds: [.serif])]
        let f = FontFilter(kinds: [.serif], weight: .heavy, italics: true, variable: true, minStyles: 8)
        let (relaxed, dropped) = f.relaxed(toMatch: catalog)
        #expect(relaxed == FontFilter(kinds: [.serif]))
        #expect(dropped == [.minStyles(8), .variable, .weight(.heavy), .italics])

        let impossible = FontFilter(kinds: [.monospace], italics: true)
        #expect(impossible.relaxed(toMatch: catalog).filter.kinds == [.monospace])
        #expect(f.relaxed(toMatch: []).filter == f) // nothing to match against: leave as is
    }
}

@Suite struct KeywordSearchParserTests {
    @Test func parsesExplicitKindsAndStyles() {
        let wedding = KeywordSearchParser.parse("elegant serif with italics for a wedding invite")
        #expect(wedding.filter.kinds == [.serif])
        #expect(wedding.filter.italics)

        let code = KeywordSearchParser.parse("chunky monospace for code")
        #expect(code.filter.kinds == [.monospace])
        #expect(code.filter.weight == .heavy)
    }

    @Test func sansSerifIsNotSerif() {
        #expect(KeywordSearchParser.parse("clean sans-serif").filter.kinds == [.sans])
        #expect(KeywordSearchParser.parse("a slab serif please").filter.kinds == [.slab])
    }

    @Test func quotedNameAndSort() {
        let plan = KeywordSearchParser.parse("\"Inter\" newest")
        #expect(plan.nameQuery == "Inter")
        #expect(plan.sort == .newest)
    }
}

@Suite struct DafontMappingTests {
    @Test func kindListingRoundTrips() {
        for kind in FontKind.allCases where kind != .slab {
            #expect(DafontMapping.kind(for: DafontMapping.listing(for: kind)) == kind)
        }
    }

    @Test func themeMatchesWholeWordsOnly() {
        #expect(DafontMapping.theme(in: "spooky halloween poster") != nil)
        #expect(DafontMapping.theme(named: "Fancy › Horror") != nil)
    }
}
