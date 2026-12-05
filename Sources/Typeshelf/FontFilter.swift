import Foundation

// Shared, source-agnostic filter model. Everything in this file is pure (no networking, no UI) so it can
// be unit-tested directly: trait derivation, matching, chip facets, relaxing, Dafont mapping and the
// deterministic keyword parser used when Apple Intelligence isn't available.

/// The broad classification of a family ("type").
enum FontKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case sans, serif, slab, display, handwriting, monospace, symbols

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sans: "Sans"
        case .serif: "Serif"
        case .slab: "Slab"
        case .display: "Display"
        case .handwriting: "Script"
        case .monospace: "Mono"
        case .symbols: "Symbols"
        }
    }

    var longLabel: String {
        switch self {
        case .sans: "Sans Serif"
        case .serif: "Serif"
        case .slab: "Slab Serif"
        case .display: "Display"
        case .handwriting: "Script & Handwriting"
        case .monospace: "Monospace"
        case .symbols: "Symbols & Dingbats"
        }
    }
}

/// Weight range a family must cover.
enum WeightFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case light, bold, heavy
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: "Thin / Light"
        case .bold: "Has Bold"
        case .heavy: "Heavy / Black"
        }
    }
}

enum WidthFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case condensed, expanded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .condensed: "Condensed"
        case .expanded: "Expanded"
        }
    }
}

/// What a family offers, derived once from source metadata (currently only Google exposes enough).
struct FontTraits: Hashable, Sendable {
    var kinds: Set<FontKind> = []
    var minWeight = 400
    var maxWeight = 400
    var hasItalic = false
    var isVariable = false
    /// Google's 1–10 stroke thickness of the default style, when known.
    var thickness: Int?
    var canBeCondensed = false
    var canBeExpanded = false

    /// Maps Google Fonts metadata onto traits.
    /// - Parameters:
    ///   - variants: style keys like `400`, `700i`.
    ///   - axes: variable axes as (tag, min, max).
    ///   - thickness/width: Google's 1–10 metrics for the default style (often missing).
    static func google(name: String, category: String, stroke: String?, classifications: [String],
                       variants: [String], axes: [(tag: String, min: Double, max: Double)],
                       thickness: Int?, width: Int?) -> FontTraits {
        var t = FontTraits()
        switch category {
        case "Sans Serif": t.kinds.insert(.sans)
        case "Serif": t.kinds.insert(.serif)
        case "Display": t.kinds.insert(.display)
        case "Handwriting": t.kinds.insert(.handwriting)
        case "Monospace": t.kinds.insert(.monospace)
        default: break
        }
        // Stroke refines serif-ness (e.g. a serif display face); slab serifs count as serifs too.
        switch stroke {
        case "Serif": t.kinds.insert(.serif)
        case "Slab Serif": t.kinds.formUnion([.slab, .serif])
        default: break
        }
        for c in classifications {
            switch c {
            case "Display": t.kinds.insert(.display)
            case "Handwriting": t.kinds.insert(.handwriting)
            case "Monospace": t.kinds.insert(.monospace)
            case "Symbols": t.kinds.insert(.symbols)
            default: break
            }
        }

        var weights = variants.compactMap { Int($0.hasSuffix("i") ? String($0.dropLast()) : $0) }
        if let w = axes.first(where: { $0.tag == "wght" }) { weights += [Int(w.min), Int(w.max)] }
        t.minWeight = weights.min() ?? 400
        t.maxWeight = weights.max() ?? 400
        t.hasItalic = variants.contains { $0.hasSuffix("i") }
            || axes.contains { ($0.tag == "ital" || $0.tag == "slnt") && $0.min != $0.max }
        t.isVariable = !axes.isEmpty
        t.thickness = thickness

        let lower = name.lowercased()
        let wdth = axes.first { $0.tag == "wdth" }
        t.canBeCondensed = (wdth.map { $0.min < 100 } ?? false) || (width.map { $0 <= 5 } ?? false)
            || ["condensed", "narrow", "compressed"].contains { lower.contains($0) }
        t.canBeExpanded = (wdth.map { $0.max > 100 } ?? false) || (width.map { $0 >= 9 } ?? false)
            || ["expanded", "extended", "wide"].contains { lower.contains($0) }
        return t
    }

    /// Maps a Fontshare family onto traits.
    /// - Parameters:
    ///   - categories: Fontshare's comma-separated categories, already split (Sans, Serif, Slab, Display,
    ///     Script, Handwritten, Blackletter).
    ///   - styles: the catalog's styles; weights, italics and variable files come from these.
    ///   - tags: free-form tags. Fontshare has no monospace category, so "Monospaced"/"Programming"/"coding"
    ///     tags (or "Mono" in the name) mark monospace. The vaguer "Code" tag is ignored.
    static func fontshare(name: String, categories: [String], styles: [FontshareStyle], tags: [String]) -> FontTraits {
        var t = FontTraits()
        for c in categories {
            switch c.lowercased() {
            case "sans": t.kinds.insert(.sans)
            case "serif": t.kinds.insert(.serif)
            case "slab": t.kinds.formUnion([.slab, .serif])
            case "display", "blackletter": t.kinds.insert(.display)
            case "script", "handwritten": t.kinds.insert(.handwriting)
            default: break
            }
        }
        let lowerTags = Set(tags.map { $0.lowercased() })
        let words = Set(name.lowercased().split(separator: " ").map(String.init))
        if !lowerTags.isDisjoint(with: ["monospaced", "monospace", "programming", "coding"]) || words.contains("mono") {
            t.kinds.insert(.monospace)
        }

        let weights = styles.map(\.weight)
        t.minWeight = weights.min() ?? 400
        t.maxWeight = weights.max() ?? 400
        t.hasItalic = styles.contains(where: \.italic)
        t.isVariable = styles.contains(where: \.variable)

        let lower = name.lowercased()
        t.canBeCondensed = ["condensed", "narrow", "compressed"].contains { lower.contains($0) }
            || !lowerTags.isDisjoint(with: ["condensed", "narrow", "compressed", "tight", "compact"])
        t.canBeExpanded = ["expanded", "extended", "wide"].contains { lower.contains($0) }
            || !lowerTags.isDisjoint(with: ["expanded", "extended", "wide"])
        return t
    }
}

/// One removable piece of an active filter, shown as a chip.
enum FilterFacet: Hashable, Sendable {
    case kind(FontKind), weight(WeightFilter), width(WidthFilter), italics, variable, minStyles(Int)

    var label: String {
        switch self {
        case let .kind(k): k.longLabel
        case let .weight(w): w.label
        case let .width(w): w.label
        case .italics: "Italics"
        case .variable: "Variable"
        case let .minStyles(n): "\(n)+ styles"
        }
    }
}

struct FontFilter: Hashable, Codable, Sendable {
    /// Any of these kinds (empty = any type).
    var kinds: Set<FontKind> = []
    var weight: WeightFilter?
    var width: WidthFilter?
    var italics = false
    var variable = false
    /// Minimum number of styles in the family (0 = any).
    var minStyles = 0

    static let styleCountOptions = [0, 4, 8, 12]

    var isEmpty: Bool { self == FontFilter() }
    var hasStyleConstraints: Bool { weight != nil || width != nil || italics || variable || minStyles > 0 }

    /// Facets in display order: kinds first (in canonical order), then style constraints.
    var facets: [FilterFacet] {
        var out = FontKind.allCases.filter(kinds.contains).map(FilterFacet.kind)
        out += styleFacets
        return out
    }

    var styleFacets: [FilterFacet] {
        var out: [FilterFacet] = []
        if let weight { out.append(.weight(weight)) }
        if let width { out.append(.width(width)) }
        if italics { out.append(.italics) }
        if variable { out.append(.variable) }
        if minStyles > 0 { out.append(.minStyles(minStyles)) }
        return out
    }

    func removing(_ facet: FilterFacet) -> FontFilter {
        var f = self
        switch facet {
        case let .kind(k): f.kinds.remove(k)
        case .weight: f.weight = nil
        case .width: f.width = nil
        case .italics: f.italics = false
        case .variable: f.variable = false
        case .minStyles: f.minStyles = 0
        }
        return f
    }

    func matches(_ item: FontItem) -> Bool {
        let t = item.traits
        if !kinds.isEmpty, kinds.isDisjoint(with: t.kinds) { return false }
        if let weight {
            switch weight {
            case .light: if !(t.minWeight <= 300 || (t.thickness ?? 5) <= 3) { return false }
            case .bold: if !(t.maxWeight >= 700 || (t.thickness ?? 5) >= 7) { return false }
            case .heavy: if !(t.maxWeight >= 800 || (t.thickness ?? 5) >= 8) { return false }
            }
        }
        if let width {
            switch width {
            case .condensed: if !t.canBeCondensed { return false }
            case .expanded: if !t.canBeExpanded { return false }
            }
        }
        if italics, !t.hasItalic { return false }
        if variable, !t.isVariable { return false }
        if minStyles > 0, (item.styleCount ?? 0) < minStyles { return false }
        return true
    }

    /// Drops the least important constraints one at a time until something in `catalog` matches.
    /// Used after natural-language search so an over-specific interpretation never shows an empty list.
    func relaxed(toMatch catalog: [FontItem]) -> (filter: FontFilter, dropped: [FilterFacet]) {
        var f = self
        var dropped: [FilterFacet] = []
        func anyMatch(_ f: FontFilter) -> Bool { catalog.isEmpty || catalog.contains(where: f.matches) }
        let order: [FilterFacet] = [.minStyles(minStyles), .variable] + (width.map { [.width($0)] } ?? [])
            + (weight.map { [.weight($0)] } ?? []) + [.italics]
        for facet in order where !anyMatch(f) {
            let next = f.removing(facet)
            if next != f { dropped.append(facet); f = next }
        }
        return (f, dropped)
    }
}

// MARK: - Search plan (output of natural-language search)

struct SearchPlan: Equatable, Sendable {
    enum Engine: Equatable, Sendable { case appleIntelligence, keywords }

    var filter = FontFilter()
    /// Only set when the user named a specific family; descriptive words never go here.
    var nameQuery = ""
    var sort: GoogleSort?
    /// The Dafont list that best fits the request (theme/category), if any.
    var dafontListing: DafontListing?
    /// Short phrase from the language model describing what to show (empty for keyword matching).
    var summary = ""
    /// Caveats such as "guessed the type from the mood" or relaxed constraints.
    var notes: [String] = []
    var engine: Engine = .keywords
    /// Why Apple Intelligence wasn't used, when it wasn't.
    var fallbackReason: String?

    /// What the plan does to the Google list, e.g. "Classic serifs with italic styles" or "Serif · Italics".
    var explanation: String {
        let head = summary.isEmpty ? KeywordSearchParser.describe(self) : summary
        return ([head] + notes).joined(separator: ". ") + "."
    }
}

// MARK: - Dafont mapping

enum DafontMapping {
    /// The Dafont category that best represents a kind. Dafont has no slab category, so slab maps to serif.
    static func categoryID(for kind: FontKind) -> Int {
        switch kind {
        case .sans: 501
        case .serif, .slab: 502
        case .monospace: 503
        case .handwriting: 603
        case .display: 112
        case .symbols: 721
        }
    }

    static func listing(for kind: FontKind) -> DafontListing {
        listing(categoryID: categoryID(for: kind)) ?? .topToday
    }

    /// Builds a listing with the same title the toolbar menu uses, so equality checks line up.
    static func listing(categoryID: Int) -> DafontListing? {
        for group in Dafont.groups {
            if let cat = group.categories.first(where: { $0.id == categoryID }) {
                return .category(cat.id, "\(group.name) › \(cat.name)")
            }
        }
        return nil
    }

    /// The kind whose shortcut corresponds to `listing`, if any (used to highlight type chips on Dafont).
    static func kind(for listing: DafontListing) -> FontKind? {
        guard case let .category(id, _) = listing else { return nil }
        return [FontKind.sans, .serif, .monospace, .handwriting, .display, .symbols].first { categoryID(for: $0) == id }
    }

    /// Theme phrases → listings. Built from `Dafont.groups` plus a few synonyms. Dingbat themes are left
    /// out so words like "logo" or "music" in a description don't land on symbol fonts, and "Basic" is
    /// covered by kinds. Ambiguous words ("modern", "school", "roman") are skipped.
    static let themes: [(phrase: String, listing: DafontListing)] = {
        var out: [(String, DafontListing)] = []
        var seen = Set<String>()
        func add(_ phrase: String, _ listing: DafontListing?) {
            guard let listing, seen.insert(phrase).inserted else { return }
            out.append((phrase, listing))
        }
        for group in Dafont.groups where !["Dingbats", "Basic"].contains(group.name) {
            for cat in group.categories where cat.name != "Various" {
                for part in cat.name.lowercased().components(separatedBy: ",") {
                    let p = part.trimmingCharacters(in: .whitespaces)
                    if p.count > 2, !["jpn", "modern", "school", "roman", "various"].contains(p) { add(p, listing(categoryID: cat.id)) }
                }
            }
        }
        let synonyms: [(String, Int)] = [
            ("spooky", 110), ("scary", 110), ("creepy", 110), ("zombie", 110),
            ("futuristic", 303), ("sci fi", 303), ("scifi", 303), ("space", 303), ("digital", 302),
            ("playful", 101), ("kids", 101), ("childish", 101), ("cowboy", 106), ("wild west", 106),
            ("70s", 103), ("hippie", 103), ("psychedelic", 103), ("grunge", 107), ("distressed", 107),
            ("worn", 107), ("glitch", 108), ("military", 114), ("xmas", 804), ("vintage", 115),
            ("blackletter", 401), ("gothic", 401), ("fraktur", 401), ("irish", 403), ("japanese", 201),
            ("wedding", 601), ("elegant", 601), ("chalk", 602), ("handwriting", 603), ("signature", 603),
            ("street", 606), ("ornamental", 112), ("monogram", 116), ("drop cap", 116),
        ]
        for (p, id) in synonyms { add(p, listing(categoryID: id)) }
        for p in ["pixel", "bitmap", "8-bit", "8bit", "retro game"] { add(p, .bitmap) }
        return out
    }()

    /// Earliest theme phrase mentioned in `text` (whole-word match), if any. Pixel fonts win over
    /// everything else because Dafont keeps them in a separate list.
    static func theme(in text: String) -> DafontListing? {
        let lower = " " + KeywordSearchParser.normalize(text) + " "
        var best: (offset: Int, listing: DafontListing)?
        for (phrase, listing) in themes {
            if listing == .bitmap, lower.contains(" \(phrase) ") || lower.contains(" \(phrase)s ") { return .bitmap }
            guard let r = lower.range(of: " \(phrase) ") ?? lower.range(of: " \(phrase)s ") else { continue }
            let offset = lower.distance(from: lower.startIndex, to: r.lowerBound)
            if best == nil || offset < best!.offset { best = (offset, listing) }
        }
        return best?.listing
    }

    /// Looks up a theme by its exact name (as produced by the language model).
    static func theme(named name: String) -> DafontListing? {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        if key == "pixel" || key == "bitmap" { return .bitmap }
        for group in Dafont.groups {
            for cat in group.categories {
                let full = "\(group.name) › \(cat.name)".lowercased()
                if key == full || key == "\(group.name) > \(cat.name)".lowercased() {
                    return .category(cat.id, "\(group.name) › \(cat.name)")
                }
            }
        }
        return themes.first { $0.phrase == key }?.listing
    }

    /// Valid theme names for the language model, e.g. "Fancy › Horror".
    static var themeNames: [String] {
        Dafont.groups.filter { !["Dingbats", "Basic"].contains($0.name) }.flatMap { g in
            g.categories.filter { $0.name != "Various" }.map { "\(g.name) › \($0.name)" }
        } + ["Pixel"]
    }

    /// Picks the Dafont list for a plan: explicit theme first (most specific), then the first kind,
    /// then a plain text search.
    static func listing(for plan: SearchPlan) -> DafontListing? {
        if let l = plan.dafontListing { return l }
        if let k = FontKind.allCases.first(where: plan.filter.kinds.contains) { return listing(for: k) }
        let q = plan.nameQuery.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? nil : .search(q)
    }
}

// MARK: - Deterministic fallback parser

/// Keyword-based interpretation of a description. Used when Apple Intelligence is unavailable or fails.
enum KeywordSearchParser {
    static func normalize(_ text: String) -> String {
        var s = text.lowercased()
        for (a, b) in [("sans-serif", "sans"), ("sans serif", "sans"), ("slab-serif", "slab"), ("slab serif", "slab"),
                       ("sci-fi", "sci fi"), ("hand-written", "handwritten"), ("old-school", "old school")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = s.replacingOccurrences(of: "[^a-z0-9\"\\- ]+", with: " ", options: .regularExpression)
        return s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static let kindWords: [FontKind: [String]] = [
        .sans: ["sans", "grotesk", "grotesque", "geometric", "humanist", "neo-grotesque"],
        .serif: ["serif", "serifs", "didone", "transitional", "oldstyle"],
        .slab: ["slab", "egyptian"],
        .display: ["display", "headline", "headlines", "poster", "decorative", "title", "titles", "logo", "signage"],
        .handwriting: ["script", "handwriting", "handwritten", "cursive", "calligraphy", "calligraphic", "brush",
                       "signature", "hand-lettered", "lettering"],
        .monospace: ["mono", "monospace", "monospaced", "code", "coding", "programming", "terminal", "fixed-width",
                     "typewriter", "developer", "editor"],
        .symbols: ["symbols", "symbol", "icons", "icon", "dingbats", "dingbat", "emoji"],
    ]

    /// Mood words only imply a kind when no explicit kind was named.
    private static let moodWords: [String: Set<FontKind>] = [
        "elegant": [.serif], "classic": [.serif], "classy": [.serif], "luxury": [.serif], "editorial": [.serif],
        "book": [.serif], "books": [.serif], "novel": [.serif], "literary": [.serif], "traditional": [.serif],
        "wedding": [.serif, .handwriting], "invitation": [.serif, .handwriting], "invite": [.serif, .handwriting],
        "romantic": [.handwriting], "friendly": [.sans], "modern": [.sans], "clean": [.sans], "minimal": [.sans],
        "minimalist": [.sans], "neutral": [.sans], "ui": [.sans], "interface": [.sans], "app": [.sans],
        "corporate": [.sans], "tech": [.sans], "startup": [.sans], "playful": [.display, .handwriting],
        "fun": [.display, .handwriting], "quirky": [.display], "kids": [.display, .handwriting],
        "retro": [.display], "vintage": [.display], "horror": [.display], "spooky": [.display],
        "futuristic": [.display], "grunge": [.display], "comic": [.display, .handwriting],
        "newspaper": [.serif], "academic": [.serif], "reading": [.serif],
    ]

    /// Whether the text names a type outright ("serif", "mono", "script"…) rather than implying one.
    static func hasExplicitKind(_ text: String) -> Bool {
        let words = Set(normalize(text).split(separator: " ").map(String.init))
        return kindWords.values.contains { !words.isDisjoint(with: $0) }
    }

    static func parse(_ text: String) -> SearchPlan {
        let norm = normalize(text)
        let words = norm.split(separator: " ").map(String.init)
        let wordSet = Set(words)
        var plan = SearchPlan()

        // Quoted text is a family name.
        if let quoted = text.firstMatch("[\"“”']([^\"“”']{2,})[\"“”']") {
            plan.nameQuery = quoted.trimmingCharacters(in: .whitespaces)
        }

        for (kind, list) in kindWords where !wordSet.isDisjoint(with: list) { plan.filter.kinds.insert(kind) }
        // "serif" inside "sans" was already normalised away; a slab request shouldn't also need plain serif.
        if plan.filter.kinds.contains(.slab) { plan.filter.kinds.remove(.serif) }
        if plan.filter.kinds.isEmpty {
            for w in words { if let k = moodWords[w] { plan.filter.kinds.formUnion(k) } }
            if !plan.filter.kinds.isEmpty { plan.notes.append("Type guessed from the mood") }
        }

        if !wordSet.isDisjoint(with: ["chunky", "heavy", "fat", "thick", "black", "ultra", "blocky", "impactful"]) {
            plan.filter.weight = .heavy
        } else if !wordSet.isDisjoint(with: ["bold", "strong", "punchy", "loud"]) {
            plan.filter.weight = .bold
        } else if !wordSet.isDisjoint(with: ["thin", "hairline", "light", "delicate", "airy", "skinny", "fine"]) {
            plan.filter.weight = .light
        }

        if !wordSet.isDisjoint(with: ["condensed", "narrow", "compressed", "tall", "tight"]) {
            plan.filter.width = .condensed
        } else if !wordSet.isDisjoint(with: ["wide", "extended", "expanded", "stretched"]) {
            plan.filter.width = .expanded
        }

        if !wordSet.isDisjoint(with: ["italic", "italics", "slanted", "oblique"]) { plan.filter.italics = true }
        if !wordSet.isDisjoint(with: ["variable", "axes", "axis"]) { plan.filter.variable = true }
        if !wordSet.isDisjoint(with: ["versatile", "superfamily", "workhorse"])
            || norm.contains("many weights") || norm.contains("lots of weights") || norm.contains("big family")
            || norm.contains("large family") {
            plan.filter.minStyles = 8
        }

        if !wordSet.isDisjoint(with: ["new", "newest", "recent", "latest", "fresh"]) { plan.sort = .newest }
        else if !wordSet.isDisjoint(with: ["trending", "hot"]) { plan.sort = .trending }
        else if !wordSet.isDisjoint(with: ["popular", "common", "safe", "reliable"]) { plan.sort = .popular }

        plan.dafontListing = DafontMapping.theme(in: norm)
        plan.engine = .keywords
        return plan
    }

    /// Short human-readable summary of a plan's Google filters, e.g. "Serif · Italics · sorted by Newest".
    static func describe(_ plan: SearchPlan) -> String {
        var parts = plan.filter.facets.map(\.label)
        if !plan.nameQuery.isEmpty { parts.append("named “\(plan.nameQuery)”") }
        if let sort = plan.sort { parts.append("sorted by \(sort.label)") }
        return parts.isEmpty ? "No specific filters found" : parts.joined(separator: " · ")
    }
}
