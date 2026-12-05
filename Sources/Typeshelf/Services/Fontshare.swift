import CoreText
import Foundation

/// One style of a Fontshare family, as listed in the catalog.
struct FontshareStyle: Hashable, Sendable, Codable {
    let id: String
    let name: String        // e.g. "Light Italic"
    let weight: Int
    let italic: Bool
    let variable: Bool
    let isDefault: Bool
    /// CDN path without an extension, e.g. `//cdn.fontshare.com/wf/AAA/BBB/CCC`.
    let file: String

    /// The bare path 404s; the CDN serves it with a `.woff2`, `.woff` or `.ttf` extension. CoreText loads all
    /// three, but the `.ttf` and `.woff2` conversions have broken name tables (PostScript and full name are
    /// literally "false", sometimes the family too), so identical names would collide. `.woff` keeps the
    /// real names and is the smallest of the files with correct names.
    var previewURL: URL? {
        let base = file.hasPrefix("//") ? "https:" + file : file
        return URL(string: base + ".woff")
    }
}

enum Fontshare {

    // MARK: Catalog

    /// The subset of `GET api.fontshare.com/v2/fonts` we use. Also the on-disk cache format.
    struct Family: Codable, Sendable {
        let name: String
        let slug: String
        let category: String?
        let license_type: String?
        let inserted_at: String?
        let views: Int?
        let views_recent: Int?
        let story: String?
        let display_publisher_as_designer: Bool?
        let publisher: Named?
        let designers: [Named]?
        let font_tags: [Named]?
        let styles: [Style]

        struct Named: Codable, Sendable { let name: String? }

        struct Style: Codable, Sendable {
            let id: String
            let file: String?
            let `default`: Bool?
            let is_italic: Bool?
            let is_variable: Bool?
            let weight: Weight?

            struct Weight: Codable, Sendable {
                let label: String?
                let weight: Int?
            }
        }
    }

    struct CatalogPage: Decodable {
        let fonts: [Family]
        let has_more: Bool?
    }

    private static let pageSize = 100
    private static var catalogCache: URL { Paths.caches.appendingPathComponent("fontshare-catalog.json") }

    /// Loads every family. Uses a cached copy younger than 3 days, falling back to it if offline.
    static func catalog(forceRefresh: Bool = false) async throws -> [FontItem] {
        let fm = FileManager.default
        let cached = try? Data(contentsOf: catalogCache)
        let age = (try? fm.attributesOfItem(atPath: catalogCache.path)[.modificationDate] as? Date)
            .map { Date().timeIntervalSince($0) } ?? .infinity

        let families: [Family]
        if let cached, age < 3 * 86400, !forceRefresh,
           let decoded = try? JSONDecoder().decode([Family].self, from: cached) {
            families = decoded
        } else {
            do {
                families = try await fetchAllFamilies()
                if let data = try? JSONEncoder().encode(families) { try? data.write(to: catalogCache, options: .atomic) }
            } catch {
                guard let cached, let decoded = try? JSONDecoder().decode([Family].self, from: cached) else { throw error }
                families = decoded
            }
        }
        return items(from: families)
    }

    /// The API pages with `offset`/`limit` and reports `has_more`.
    private static func fetchAllFamilies() async throws -> [Family] {
        var all: [Family] = []
        var offset = 0
        while true {
            var comps = URLComponents(string: "https://api.fontshare.com/v2/fonts")!
            comps.queryItems = [.init(name: "offset", value: String(offset)), .init(name: "limit", value: String(pageSize))]
            let data = try await HTTP.data(comps.url!, cachePolicy: .reloadIgnoringLocalCacheData)
            let page = try decodePage(data)
            all += page.fonts
            offset += page.fonts.count
            // Guard against an API that ignores paging and keeps returning the same page.
            guard page.has_more == true, !page.fonts.isEmpty, offset < 5000 else { break }
        }
        var seen = Set<String>()
        return all.filter { seen.insert($0.slug).inserted }
    }

    static func decodePage(_ data: Data) throws -> CatalogPage {
        try JSONDecoder().decode(CatalogPage.self, from: data)
    }

    /// Turns catalog families into list items. Popularity/trending become ranks (lower = more popular),
    /// matching how Google's catalog reports them, so `GoogleSort` works unchanged.
    static func items(from families: [Family]) -> [FontItem] {
        let popularRank = rankMap(families) { $0.views ?? 0 }
        let trendingRank = rankMap(families) { $0.views_recent ?? 0 }
        return families.map { f in
            var item = FontItem(source: .fontshare, key: f.slug, name: f.name.trimmingCharacters(in: .whitespaces))
            item.category = (f.category ?? "")
                .components(separatedBy: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
            item.author = author(of: f)
            item.license = licenseName(f.license_type)
            item.fontshareStyles = styles(of: f)
            item.styleCount = item.fontshareStyles.filter { !$0.variable }.count
            item.popularity = popularRank[f.slug] ?? .max
            item.trending = trendingRank[f.slug] ?? .max
            item.dateAdded = f.inserted_at ?? ""
            item.summary = f.story?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            item.tags = (f.font_tags ?? []).compactMap { $0.name?.trimmingCharacters(in: .whitespaces).nilIfEmpty }
            item.traits = .fontshare(name: item.name, categories: item.category.components(separatedBy: ", "),
                                     styles: item.fontshareStyles, tags: item.tags)
            return item
        }
    }

    static func author(of f: Family) -> String? {
        let designers = (f.designers ?? []).compactMap { $0.name?.trimmingCharacters(in: .whitespaces).nilIfEmpty }
        let publisher = f.publisher?.name?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        if f.display_publisher_as_designer == true, let publisher { return publisher }
        return designers.isEmpty ? publisher : designers.joined(separator: ", ")
    }

    static func styles(of f: Family) -> [FontshareStyle] {
        f.styles.compactMap { s in
            guard let file = s.file, !file.isEmpty else { return nil }
            let italic = s.is_italic ?? false
            let weight = s.weight?.weight ?? 400
            let variable = s.is_variable ?? false
            let name = s.weight?.label?.trimmingCharacters(in: .whitespaces).nilIfEmpty
                ?? (variable ? (italic ? "Variable Italic" : "Variable") : WeightName.name(for: weight, italic: italic))
            return FontshareStyle(id: s.id, name: name, weight: weight, italic: italic, variable: variable,
                                  isDefault: s.default ?? false, file: file)
        }
        .sorted { ($0.variable ? 1 : 0, $0.italic ? 1 : 0, $0.weight) < ($1.variable ? 1 : 0, $1.italic ? 1 : 0, $1.weight) }
    }

    private static func rankMap(_ families: [Family], by metric: (Family) -> Int) -> [String: Int] {
        let sorted = families.sorted { metric($0) > metric($1) }
        var out: [String: Int] = [:]
        for (i, f) in sorted.enumerated() where out[f.slug] == nil { out[f.slug] = i + 1 }
        return out
    }

    // MARK: Licenses

    struct License {
        let name: String
        let summary: String
        let url: URL
    }

    static func license(for type: String?) -> License? {
        switch type {
        case "itf_ffl":
            License(name: "ITF Free Font License",
                    summary: "Free for personal and commercial use. You can’t sell, redistribute or modify the font files themselves.",
                    url: URL(string: "https://www.fontshare.com/licenses/itf-free-font-license")!)
        case "sil_ofl":
            License(name: "SIL Open Font License",
                    summary: "Open source. Free to use, modify and redistribute, as long as the fonts aren’t sold on their own.",
                    url: URL(string: "https://www.fontshare.com/licenses/sil-open-font-license")!)
        default: nil
        }
    }

    static func licenseName(_ type: String?) -> String? {
        if let known = license(for: type) { return known.name }
        guard let type, !type.isEmpty else { return nil }
        return type.replacingOccurrences(of: "_", with: " ").uppercased()
    }

    /// Reverse of `licenseName`, for the detail pane.
    static func license(named name: String?) -> License? {
        ["itf_ffl", "sil_ofl"].lazy.compactMap { license(for: $0) }.first { $0.name == name }
    }

    // MARK: Previews (cached on disk, never installed)

    static func cacheDir(for slug: String) -> URL {
        Paths.caches.appendingPathComponent("fontshare", isDirectory: true)
            .appendingPathComponent(safeComponent(slug), isDirectory: true)
    }

    /// Slugs and style ids come from the network; keep them to a safe single path component.
    static func safeComponent(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "_" : cleaned
    }

    /// The style shown in list rows: the catalog's default, else the first static upright style.
    static func previewStyle(_ styles: [FontshareStyle]) -> FontshareStyle? {
        let statics = styles.filter { !$0.variable }
        return statics.first(where: \.isDefault)
            ?? statics.first { !$0.italic && $0.weight == 400 }
            ?? statics.first { !$0.italic }
            ?? styles.first
    }

    /// Downloads one style's WOFF into `~/Library/Caches/Typeshelf/fontshare/<slug>/styles/` (or reads it from there).
    static func styleData(_ style: FontshareStyle, slug: String) async throws -> Data {
        let dir = cacheDir(for: slug).appendingPathComponent("styles", isDirectory: true)
        let file = dir.appendingPathComponent(safeComponent(style.id) + ".woff")
        if let data = try? Data(contentsOf: file), !FontLoader.descriptors(from: data).isEmpty { return data }
        guard let url = style.previewURL else { throw URLError(.badURL) }
        let data = try await HTTP.data(url)
        guard !FontLoader.descriptors(from: data).isEmpty else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Fontshare sent a file that isn’t a font."])
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }

    static func previewDescriptor(for item: FontItem) async -> CTFontDescriptor? {
        guard let style = previewStyle(item.fontshareStyles),
              let data = try? await styleData(style, slug: item.key) else { return nil }
        return FontLoader.descriptors(from: data).first
    }

    /// Every static style (or the variable ones, if that's all there is) for the detail pane.
    static func faces(for item: FontItem) async throws -> [FontFace] {
        let statics = item.fontshareStyles.filter { !$0.variable }
        let styles = statics.isEmpty ? item.fontshareStyles : statics
        let slug = item.key
        return try await withThrowingTaskGroup(of: FontFace?.self) { group in
            for style in styles {
                group.addTask {
                    let data = try await styleData(style, slug: slug)
                    return FontLoader.descriptors(from: data).first.map {
                        FontFace(descriptor: $0, id: style.id, styleOverride: style.name)
                    }
                }
            }
            var out: [FontFace] = []
            for try await f in group { if let f { out.append(f) } }
            return out.sorted { ($0.italic ? 1 : 0, $0.weight) < ($1.italic ? 1 : 0, $1.weight) }
        }
    }

    // MARK: Download (for installing)

    /// Downloads the family zip into `directory`, unpacks it there and returns the files worth installing.
    static func download(slug: String, into directory: URL) async throws -> [URL] {
        guard let enc = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))),
              let url = URL(string: "https://api.fontshare.com/v2/fonts/download/\(enc)") else { throw URLError(.badURL) }
        let data = try await HTTP.data(url, cachePolicy: .reloadIgnoringLocalCacheData)
        let zip = directory.appendingPathComponent("fontshare.zip")
        try data.write(to: zip, options: .atomic)
        let extracted = directory.appendingPathComponent("files", isDirectory: true)
        try await Dafont.unzip(zip, to: extracted)
        try? FileManager.default.removeItem(at: zip)

        let subpaths = (try? FileManager.default.subpathsOfDirectory(atPath: extracted.path)) ?? []
        let chosen = installableFiles(subpaths)
        guard !chosen.isEmpty else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "The download didn’t contain any font files."])
        }
        return chosen.map { extracted.appendingPathComponent($0) }
    }

    /// Picks which files from an unpacked Fontshare zip to install.
    ///
    /// Zips look like `<Name>_Complete/Fonts/{OTF,TTF,WEB}/…` plus `License/`. `WEB` holds webfont copies
    /// (and duplicate TTFs) and is skipped. Static files win over variable ones: Fontshare's variable TTFs
    /// register as a separate "<Name> Variable" family, so installing them would put an unexpected name in
    /// font menus. Variable files are only used when there are no statics. When a static style exists as both
    /// OTF and TTF, the OTF is kept.
    static func installableFiles(_ relativePaths: [String]) -> [String] {
        let fonts = relativePaths.filter { path in
            let comps = path.split(separator: "/").map { $0.lowercased() }
            guard let last = comps.last, !last.hasPrefix("._"), !comps.contains("__macosx") else { return false }
            return Paths.fontExtensions.contains((last as NSString).pathExtension)
        }
        let desktop = fonts.filter { !$0.split(separator: "/").contains { $0.lowercased() == "web" } }
        let pool = desktop.isEmpty ? fonts : desktop

        let isVariable: (String) -> Bool = { ($0 as NSString).lastPathComponent.lowercased().contains("variable") }
        let variable = pool.filter(isVariable)
        let staticFiles = pool.filter { !isVariable($0) }
        let byStem = Dictionary(grouping: staticFiles) {
            (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        }
        let statics = byStem.values.compactMap { group in
            group.first { ($0 as NSString).pathExtension.lowercased() == "otf" } ?? group.first
        }

        return (statics.isEmpty ? variable : statics).sorted()
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
