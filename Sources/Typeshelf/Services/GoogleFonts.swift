import CoreText
import Foundation

enum GoogleFonts {
    static let categories = ["Sans Serif", "Serif", "Display", "Handwriting", "Monospace"]

    // MARK: Catalog

    private struct Metadata: Decodable {
        let familyMetadataList: [Family]

        struct Family: Decodable {
            let family: String
            let category: String?
            let stroke: String?
            let classifications: [String]?
            let fonts: [String: Metrics]?
            let axes: [Axis]?
            let designers: [String]?
            let popularity: Int?
            let trending: Int?
            let dateAdded: String?
            let size: Int?
        }

        struct Metrics: Decodable {
            let thickness: Int?
            let width: Int?
        }

        struct Axis: Decodable {
            let tag: String
            let min: Double
            let max: Double
        }
    }

    private static var catalogCache: URL { Paths.caches.appendingPathComponent("google-metadata.json") }

    /// Loads the full family list. Uses a cached copy younger than 3 days, falling back to it if offline.
    static func catalog(forceRefresh: Bool = false) async throws -> [FontItem] {
        let fm = FileManager.default
        let cached = try? Data(contentsOf: catalogCache)
        let age = (try? fm.attributesOfItem(atPath: catalogCache.path)[.modificationDate] as? Date)
            .map { Date().timeIntervalSince($0) } ?? .infinity

        var data: Data
        if let cached, age < 3 * 86400, !forceRefresh {
            data = cached
        } else {
            do {
                data = try await HTTP.data(URL(string: "https://fonts.google.com/metadata/fonts")!,
                                           cachePolicy: .reloadIgnoringLocalCacheData)
                data = stripXSSIPrefix(data)
                try? data.write(to: catalogCache, options: .atomic)
            } catch {
                guard let cached else { throw error }
                data = cached
            }
        }
        return try parseCatalog(data)
    }

    /// Decodes the `metadata/fonts` response (with or without the XSSI prefix) into font items.
    static func parseCatalog(_ data: Data) throws -> [FontItem] {
        let meta = try JSONDecoder().decode(Metadata.self, from: stripXSSIPrefix(data))
        return meta.familyMetadataList.map { f in
            let variants = sortVariants(Array((f.fonts ?? [:]).keys))
            var item = FontItem(source: .google, key: f.family, name: f.family)
            item.category = f.category ?? ""
            item.author = f.designers?.joined(separator: ", ")
            item.license = "Open source (OFL / Apache)"
            item.styleCount = variants.count
            item.variants = variants
            item.popularity = f.popularity ?? .max
            item.trending = f.trending ?? .max
            item.dateAdded = f.dateAdded ?? ""
            item.byteSize = f.size ?? 0
            let metrics = f.fonts?[defaultVariant(variants)]
            item.traits = .google(name: f.family, category: item.category, stroke: f.stroke,
                                  classifications: f.classifications ?? [], variants: variants,
                                  axes: (f.axes ?? []).map { ($0.tag, $0.min, $0.max) },
                                  thickness: metrics?.thickness, width: metrics?.width)
            return item
        }
    }

    static func stripXSSIPrefix(_ data: Data) -> Data {
        guard let brace = data.firstIndex(of: UInt8(ascii: "{")) else { return data }
        return data[brace...]
    }

    // MARK: Variants & CSS API

    struct Variant: Hashable {
        let weight: Int
        let italic: Bool
        init?(_ key: String) {
            italic = key.hasSuffix("i")
            guard let w = Int(italic ? String(key.dropLast()) : key) else { return nil }
            weight = w
        }
        init(weight: Int, italic: Bool) { self.weight = weight; self.italic = italic }
        var name: String { WeightName.name(for: weight, italic: italic) }
    }

    static func sortVariants(_ keys: [String]) -> [String] {
        keys.sorted { a, b in
            guard let va = Variant(a), let vb = Variant(b) else { return a < b }
            return (va.italic ? 1 : 0, va.weight) < (vb.italic ? 1 : 0, vb.weight)
        }
    }

    static func defaultVariant(_ variants: [String]) -> String {
        variants.contains("400") ? "400" : (variants.first { !$0.hasSuffix("i") } ?? variants.first ?? "400")
    }

    /// Builds the `family=` value for the CSS2 API, e.g. `Roboto:ital,wght@0,400;1,700`.
    static func familySpec(_ family: String, variants: [String]) -> String {
        let name = family.addingPercentEncoding(withAllowedCharacters: .alphanumerics)?
            .replacingOccurrences(of: "%20", with: "+") ?? family
        let parsed = variants.compactMap(Variant.init)
        if parsed.isEmpty || parsed == [Variant(weight: 400, italic: false)] { return name }
        if parsed.contains(where: \.italic) {
            let tuples = parsed.sorted { ($0.italic ? 1 : 0, $0.weight) < ($1.italic ? 1 : 0, $1.weight) }
                .map { "\($0.italic ? 1 : 0),\($0.weight)" }
            return "\(name):ital,wght@\(tuples.joined(separator: ";"))"
        }
        return "\(name):wght@\(parsed.map(\.weight).sorted().map(String.init).joined(separator: ";"))"
    }

    struct FaceRef { let weight: Int; let italic: Bool; let url: URL }

    static func cssFaces(family: String, variants: [String], text: String? = nil) async throws -> [FaceRef] {
        var s = "https://fonts.googleapis.com/css2?family=\(familySpec(family, variants: variants))&display=swap"
        if let text, let enc = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            s += "&text=\(enc)"
        }
        guard let url = URL(string: s) else { return [] }
        let css = try await HTTP.string(url)
        return css.allMatches("@font-face\\s*\\{([^}]*)\\}").compactMap { m in
            let block = m[1]
            guard let src = block.firstMatch("src:\\s*url\\(([^)]+)\\)"), let u = URL(string: src) else { return nil }
            let style = block.firstMatch("font-style:\\s*(\\w+)") ?? "normal"
            let weight = Int(block.firstMatch("font-weight:\\s*(\\d+)") ?? "400") ?? 400
            return FaceRef(weight: weight, italic: style == "italic", url: u)
        }
    }

    // MARK: Previews

    /// A tiny subset font containing only the glyphs needed to draw `text` (what fonts.google.com does).
    static func previewDescriptor(for item: FontItem, text: String) async -> CTFontDescriptor? {
        let variant = defaultVariant(item.variants)
        guard let face = try? await cssFaces(family: item.key, variants: [variant], text: text).first,
              let data = try? await HTTP.data(face.url) else { return nil }
        return FontLoader.descriptors(from: data).first
    }

    /// Full faces for every style, for the detail view.
    static func faces(for item: FontItem) async throws -> [FontFace] {
        var variants = item.variants
        // Very large families (e.g. CJK) can be tens of MB per style; only preview the default one.
        if item.byteSize > 3_000_000 { variants = [defaultVariant(variants)] }
        let refs = try await cssFaces(family: item.key, variants: variants)
        return try await withThrowingTaskGroup(of: (Int, FontFace?).self) { group in
            for (i, ref) in refs.enumerated() {
                group.addTask {
                    let data = try await HTTP.data(ref.url)
                    let face = FontLoader.descriptors(from: data).first.map {
                        FontFace(descriptor: $0, id: "\(ref.weight)\(ref.italic ? "i" : "")",
                                 styleOverride: WeightName.name(for: ref.weight, italic: ref.italic))
                    }
                    return (i, face)
                }
            }
            var out: [(Int, FontFace)] = []
            for try await (i, f) in group { if let f { out.append((i, f)) } }
            return out.map(\.1).sorted { ($0.italic ? 1 : 0, $0.weight) < ($1.italic ? 1 : 0, $1.weight) }
        }
    }

    // MARK: Download

    struct DownloadList: Decodable {
        let manifest: Manifest
        struct Manifest: Decodable { let fileRefs: [FileRef] }
        struct FileRef: Decodable, Equatable { let filename: String; let url: URL }
    }

    /// Picks the font files to install from a `download/list` response: variable files unless
    /// `preferStatic` is set (falling back to whichever kind exists). Empty if there are none.
    static func downloadFiles(from data: Data, preferStatic: Bool) throws -> [DownloadList.FileRef] {
        let list = try JSONDecoder().decode(DownloadList.self, from: stripXSSIPrefix(data))
        let all = list.manifest.fileRefs.filter {
            Paths.fontExtensions.contains(($0.filename as NSString).pathExtension.lowercased())
        }
        let statics = all.filter { $0.filename.hasPrefix("static/") }
        let variable = all.filter { !$0.filename.hasPrefix("static/") }
        return if preferStatic, !statics.isEmpty { statics }
            else if !variable.isEmpty { variable } else { statics }
    }

    /// Downloads the installable font files for a family into `directory`.
    static func download(family: String, preferStatic: Bool, into directory: URL) async throws -> [URL] {
        var comps = URLComponents(string: "https://fonts.google.com/download/list")!
        comps.queryItems = [URLQueryItem(name: "family", value: family)]
        let data = try await HTTP.data(comps.url!, cachePolicy: .reloadIgnoringLocalCacheData)
        let chosen = try downloadFiles(from: data, preferStatic: preferStatic)
        guard !chosen.isEmpty else { throw CocoaError(.fileNoSuchFile) }

        return try await withThrowingTaskGroup(of: URL.self) { group in
            for ref in chosen {
                group.addTask {
                    let data = try await HTTP.data(ref.url)
                    let dest = directory.appendingPathComponent((ref.filename as NSString).lastPathComponent)
                    try data.write(to: dest, options: .atomic)
                    return dest
                }
            }
            var urls: [URL] = []
            for try await u in group { urls.append(u) }
            return urls
        }
    }
}
