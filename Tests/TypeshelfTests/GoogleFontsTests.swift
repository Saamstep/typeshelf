import Foundation
import Testing
@testable import Typeshelf

@Suite struct GoogleFontsTests {
    // MARK: XSSI prefix

    @Test func stripsXSSIPrefix() {
        let raw = Data(")]}'\n{\"a\":1}".utf8)
        #expect(String(decoding: GoogleFonts.stripXSSIPrefix(raw), as: UTF8.self) == "{\"a\":1}")
    }

    @Test func leavesPlainJSONAlone() {
        let raw = Data("{\"a\":{\"b\":2}}".utf8)
        #expect(GoogleFonts.stripXSSIPrefix(raw) == raw)
    }

    @Test func leavesDataWithoutBraceAlone() {
        let raw = Data("not json".utf8)
        #expect(GoogleFonts.stripXSSIPrefix(raw) == raw)
    }

    // MARK: Catalog

    @Test func parsesCatalogFixture() throws {
        let items = try GoogleFonts.parseCatalog(Fixture.data("google-metadata.json"))
        #expect(items.map(\.name) == ["Roboto", "Noto Serif JP", "Bare Minimum"])

        let roboto = try #require(items.first)
        #expect(roboto.id == "google:Roboto")
        #expect(roboto.source == .google)
        #expect(roboto.key == "Roboto")
        #expect(roboto.category == "Sans Serif")
        #expect(roboto.author == "Christian Robertson, Paratype")
        #expect(roboto.variants == ["100", "400", "700", "400i", "700i"])
        #expect(roboto.styleCount == 5)
        #expect(roboto.popularity == 1)
        #expect(roboto.trending == 120)
        #expect(roboto.dateAdded == "2013-01-09")
        #expect(roboto.byteSize == 1_048_576)
        #expect(roboto.webURL?.absoluteString == "https://fonts.google.com/specimen/Roboto")
    }

    @Test func catalogDefaultsForMissingFields() throws {
        let items = try GoogleFonts.parseCatalog(Fixture.data("google-metadata.json"))
        let bare = try #require(items.last)
        #expect(bare.category == "")
        #expect(bare.author == nil)
        #expect(bare.variants.isEmpty)
        #expect(bare.styleCount == 0)
        #expect(bare.popularity == .max)
        #expect(bare.trending == .max)
        #expect(bare.dateAdded == "")
        #expect(bare.byteSize == 0)
    }

    @Test func catalogParsesWithoutPrefix() throws {
        let json = #"{"familyMetadataList":[{"family":"Inter","fonts":{"400":{}}}]}"#
        let items = try GoogleFonts.parseCatalog(Data(json.utf8))
        #expect(items.map(\.id) == ["google:Inter"])
    }

    @Test func catalogRejectsGarbage() {
        #expect(throws: (any Error).self) { try GoogleFonts.parseCatalog(Data("<html>".utf8)) }
    }

    // MARK: Download manifest

    @Test func prefersVariableFilesByDefault() throws {
        let files = try GoogleFonts.downloadFiles(from: Fixture.data("google-download-list.json"), preferStatic: false)
        #expect(files.map(\.filename) == ["Inter-VariableFont_opsz,wght.ttf", "Inter-Italic-VariableFont_opsz,wght.ttf"])
        #expect(files.first?.url.absoluteString == "https://fonts.gstatic.com/s/a/Inter-Variable.ttf")
    }

    @Test func picksStaticFilesWhenPreferred() throws {
        let files = try GoogleFonts.downloadFiles(from: Fixture.data("google-download-list.json"), preferStatic: true)
        #expect(files.map(\.filename) == ["static/Inter_18pt-Regular.ttf", "static/Inter_18pt-Bold.ttf"])
    }

    @Test(arguments: [false, true])
    func fallsBackToStaticWhenNoVariable(preferStatic: Bool) throws {
        let files = try GoogleFonts.downloadFiles(from: downloadList(["static/A-Regular.ttf", "OFL.txt"]),
                                                  preferStatic: preferStatic)
        #expect(files.map(\.filename) == ["static/A-Regular.ttf"])
    }

    @Test func fallsBackToVariableWhenNoStatic() throws {
        let files = try GoogleFonts.downloadFiles(from: downloadList(["A.ttf", "B.OTF"]), preferStatic: true)
        #expect(files.map(\.filename) == ["A.ttf", "B.OTF"])
    }

    @Test func emptyWhenNoFontFiles() throws {
        let files = try GoogleFonts.downloadFiles(from: downloadList(["OFL.txt", "static/x.png"]), preferStatic: false)
        #expect(files.isEmpty)
    }

    private func downloadList(_ names: [String]) -> Data {
        let refs = names.map { #"{"filename":"\#($0)","url":"https://example.invalid/\#($0)"}"# }
        return Data(#")]}'{"manifest":{"fileRefs":[\#(refs.joined(separator: ","))]}}"#.utf8)
    }

    // MARK: Variants & CSS spec

    @Test func sortsVariantsUprightFirstThenByWeight() {
        #expect(GoogleFonts.sortVariants(["700i", "400", "900", "100i", "300"]) == ["300", "400", "900", "100i", "700i"])
    }

    @Test func defaultVariant() {
        #expect(GoogleFonts.defaultVariant(["300", "400", "700"]) == "400")
        #expect(GoogleFonts.defaultVariant(["100i", "300", "700"]) == "300")
        #expect(GoogleFonts.defaultVariant(["400i"]) == "400i")
        #expect(GoogleFonts.defaultVariant([]) == "400")
    }

    @Test func familySpec() {
        #expect(GoogleFonts.familySpec("Roboto", variants: []) == "Roboto")
        #expect(GoogleFonts.familySpec("Open Sans", variants: ["400"]) == "Open+Sans")
        #expect(GoogleFonts.familySpec("Inter", variants: ["700", "300"]) == "Inter:wght@300;700")
        #expect(GoogleFonts.familySpec("Roboto Mono", variants: ["700i", "400", "400i"])
            == "Roboto+Mono:ital,wght@0,400;1,400;1,700")
    }

    @Test func variantParsing() throws {
        let v = try #require(GoogleFonts.Variant("700i"))
        #expect(v.weight == 700 && v.italic)
        #expect(v.name == "Bold Italic")
        #expect(GoogleFonts.Variant("regular") == nil)
    }

    @Test func weightNames() {
        #expect(WeightName.name(for: 100, italic: false) == "Thin")
        #expect(WeightName.name(for: 400, italic: false) == "Regular")
        #expect(WeightName.name(for: 400, italic: true) == "Italic")
        #expect(WeightName.name(for: 600, italic: false) == "SemiBold")
        #expect(WeightName.name(for: 900, italic: true) == "Black Italic")
    }
}
