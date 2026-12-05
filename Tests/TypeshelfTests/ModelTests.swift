import Foundation
import Testing
@testable import Typeshelf

@Suite struct ModelTests {
    @Test func fontItemIDs() {
        #expect(FontItem(source: .google, key: "Open Sans", name: "Open Sans").id == "google:Open Sans")
        #expect(FontItem(source: .dafont, key: "pixel_grotesk", name: "Pixel Grotesk").id == "dafont:pixel_grotesk")
        #expect(FontItem(source: .other, key: "x", name: "X").id == "other:x")
    }

    @Test func webURLs() {
        #expect(FontItem(source: .google, key: "Open Sans", name: "Open Sans").webURL?.absoluteString
            == "https://fonts.google.com/specimen/Open+Sans")
        #expect(FontItem(source: .dafont, key: "k", name: "K").webURL == nil)
        #expect(FontItem(source: .other, key: "k", name: "K").webURL == nil)
    }

    @Test func metaLine() {
        var item = FontItem(source: .google, key: "A", name: "A")
        #expect(item.metaLine == "")
        item.category = "Serif"
        item.styleCount = 1
        item.author = "Jane"
        #expect(item.metaLine == "Serif · 1 style · Jane")
        item.styleCount = 3
        item.author = ""
        #expect(item.metaLine == "Serif · 3 styles")
    }

    @Test func installedFamilyMatchingIgnoresCaseAndWhitespace() {
        let family = InstalledFamily(family: "Roboto Mono", files: [], styles: [], source: .other, installedAt: nil)
        #expect(family.matches("Roboto Mono"))
        #expect(family.matches("roboto mono"))
        #expect(family.matches("Roboto Mono  "))
        #expect(family.matches("\tROBOTO MONO\n"))
        #expect(!family.matches("Roboto"))
        #expect(!family.matches("RobotoMono"))
    }

    @Test func htmlDecoding() {
        #expect("Tom &amp; Jerry &lt;3&gt; &quot;hi&quot; &#39;x&#39;&nbsp;".htmlDecoded == "Tom & Jerry <3> \"hi\" 'x' ")
        #expect("&#233;&#x00FC;".htmlDecoded == "éü")
        #expect("no entities".htmlDecoded == "no entities")
    }

    @Test func stripTags() {
        #expect("<a href=\"x\">Bar<span>code</span></a>".strippingTags == "Barcode")
    }

    @Test func regexHelpers() {
        #expect("key=abc&x=1".firstMatch("key=([^&]+)") == "abc")
        #expect("nothing".firstMatch("key=(\\w+)") == nil)
        #expect("a1 b2".allMatches("(\\w)(\\d)").map { $0[1] + $0[2] } == ["a1", "b2"])
    }
}
