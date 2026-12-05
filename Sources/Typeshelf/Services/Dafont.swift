import AppKit
import CoreImage
import Foundation

enum DafontListing: Hashable {
    case topToday, topAllTime, newest, bitmap
    case category(Int, String)
    case search(String)

    var title: String {
        switch self {
        case .topToday: "Top Today"
        case .topAllTime: "Top All-Time"
        case .newest: "New"
        case .bitmap: "Pixel, Bitmap"
        case let .category(_, name): name
        case let .search(q): "“\(q)”"
        }
    }

    func url(page: Int, previewText: String) -> URL {
        var comps = URLComponents(string: "https://www.dafont.com/")!
        var items: [URLQueryItem] = []
        switch self {
        case .topToday: comps.path = "/top.php"
        case .topAllTime: comps.path = "/top.php"; items.append(.init(name: "period", value: "2"))
        case .newest: comps.path = "/new.php"
        case .bitmap: comps.path = "/bitmap.php"
        case let .category(id, _):
            comps.path = "/theme.php"
            items += [.init(name: "cat", value: String(id)), .init(name: "sort", value: "pop")]
        case let .search(q):
            comps.path = "/search.php"
            items.append(.init(name: "q", value: q))
        }
        // Passing custom text makes dafont return dynamic preview URLs we can re-template later.
        items += [
            .init(name: "text", value: previewText),
            .init(name: "psize", value: "l"),
            .init(name: "fpp", value: "50"),
            .init(name: "page", value: String(page)),
        ]
        comps.queryItems = items
        return comps.url!
    }
}

enum Dafont {
    struct Group: Identifiable {
        let name: String
        let categories: [(id: Int, name: String)]
        var id: String { name }
    }

    static let groups: [Group] = [
        Group(name: "Fancy", categories: [
            (101, "Cartoon"), (102, "Comic"), (103, "Groovy"), (104, "Old School"), (105, "Curly"),
            (106, "Western"), (107, "Eroded"), (108, "Distorted"), (109, "Destroy"), (110, "Horror"),
            (111, "Fire, Ice"), (112, "Decorative"), (113, "Typewriter"), (114, "Stencil, Army"),
            (115, "Retro"), (116, "Initials"), (117, "Grid"), (118, "Various"),
        ]),
        Group(name: "Foreign Look", categories: [
            (201, "Chinese, Jpn"), (202, "Arabic"), (203, "Mexican"), (204, "Roman, Greek"),
            (205, "Russian"), (206, "Various"),
        ]),
        Group(name: "Techno", categories: [(301, "Square"), (302, "LCD"), (303, "Sci-fi"), (304, "Various")]),
        Group(name: "Gothic", categories: [
            (401, "Medieval"), (402, "Modern"), (403, "Celtic"), (404, "Initials"), (405, "Various"),
        ]),
        Group(name: "Basic", categories: [
            (501, "Sans Serif"), (502, "Serif"), (503, "Fixed Width"), (504, "Various"),
        ]),
        Group(name: "Script", categories: [
            (601, "Calligraphy"), (602, "School"), (603, "Handwritten"), (604, "Brush"),
            (605, "Trash"), (606, "Graffiti"), (607, "Old School"), (608, "Various"),
        ]),
        Group(name: "Dingbats", categories: [
            (701, "Alien"), (702, "Animals"), (703, "Asian"), (704, "Ancient"), (705, "Runes, Elvish"),
            (706, "Esoteric"), (707, "Fantastic"), (708, "Horror"), (709, "Games"), (710, "Shapes"),
            (711, "Bar Code"), (712, "Nature"), (713, "Sport"), (714, "Heads"), (715, "Kids"),
            (716, "TV, Movie"), (717, "Logos"), (718, "Sexy"), (719, "Army"), (720, "Music"), (721, "Various"),
        ]),
        Group(name: "Holiday", categories: [
            (801, "Valentine"), (802, "Easter"), (803, "Halloween"), (804, "Christmas"), (805, "Various"),
        ]),
    ]

    struct Page {
        let items: [FontItem]
        let lastPage: Int
    }

    // MARK: Listing

    static func fetch(_ listing: DafontListing, page: Int, previewText: String) async throws -> Page {
        let html = try await HTTP.string(listing.url(page: page, previewText: previewText), userAgent: HTTP.dafontUA)
        return parse(html)
    }

    static func parse(_ html: String) -> Page {
        let marker = "<div class=\"lv1left dfbg\">"
        let chunks = html.components(separatedBy: marker).dropFirst()
        let items: [FontItem] = chunks.compactMap { chunk in
            guard let key = chunk.firstMatch("dl\\.dafont\\.com/dl/\\?f=([^\"&]+)"),
                  let name = parseName(chunk) else { return nil }
            var item = FontItem(source: .dafont, key: key, name: name)
            item.pageSlug = chunk.firstMatch("href=\"([^\"/?]+)\\.font[?\"]")
            item.author = chunk.firstMatch(" by <a [^>]*>(.*?)</a>")?.strippingTags.htmlDecoded
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFD}")))
            if let cats = chunk.firstMatch("<div class=\"lv1right dfbg\">(.*?)</div>") {
                item.category = (cats.components(separatedBy: "[").first ?? cats).strippingTags.htmlDecoded
                    .replacingOccurrences(of: "in ", with: "", options: .anchored)
                    .replacingOccurrences(of: ">", with: "›")
                    .trimmingCharacters(in: .whitespaces)
                if item.category.hasPrefix("(") { item.category = "Bitmap " + item.category }
            }
            item.downloads = chunk.firstMatch("<span class=\"light\">(.*?)</span>")?.strippingTags.htmlDecoded
                .trimmingCharacters(in: .whitespaces)
            item.license = chunk.firstMatch("faq\\.php#copyright\">(.*?)</a>")?.strippingTags.htmlDecoded
            if let n = chunk.firstMatch("(\\d+) font files") { item.styleCount = Int(n) } else { item.styleCount = 1 }
            if let raw = chunk.firstMatch("background-image:url\\(([^)]*(?:preview\\.php|preview_bitmap\\.php|/img/preview/)[^)]*)\\)") {
                let abs = raw.hasPrefix("//") ? "https:" + raw : (raw.hasPrefix("/") ? "https://www.dafont.com" + raw : raw)
                item.previewTemplate = URL(string: abs.htmlDecoded)
            }
            return item
        }
        let lastPage = html.allMatches("[?&]page=(\\d+)").compactMap { Int($0[1]) }.max() ?? 1
        return Page(items: items, lastPage: lastPage)
    }

    /// Listing pages wrap the name in <strong>; search results don't (and highlight matches).
    private static func parseName(_ chunk: String) -> String? {
        if let strong = chunk.firstMatch("<strong>(.*?)</strong>") {
            return strong.strippingTags.htmlDecoded.trimmingCharacters(in: .whitespaces)
        }
        guard var left = chunk.components(separatedBy: "</div>").first else { return nil }
        left = left.replacingOccurrences(of: "<span title=[^>]*>.*?</span>", with: "", options: .regularExpression)
        left = left.components(separatedBy: " by <a").first ?? left
        let name = left.strippingTags.htmlDecoded
            .replacingOccurrences(of: "^\\s*\\d+\\.\\s*", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    // MARK: Preview images

    /// Fetches a dafont preview PNG and turns it into a template image (glyphs opaque, background clear)
    /// so it can be tinted to match light or dark mode.
    static func previewImage(_ url: URL) async -> NSImage? {
        guard let data = try? await HTTP.data(url, userAgent: HTTP.dafontUA, referer: "https://www.dafont.com/"),
              let input = CIImage(data: data) else { return nil }
        let inverted = input.applyingFilter("CIColorInvert")
        let alpha = inverted.applyingFilter("CIMaskToAlpha")
        let ctx = CIContext(options: [.useSoftwareRenderer: false])
        guard let cg = ctx.createCGImage(alpha, from: alpha.extent) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        image.isTemplate = true
        return image
    }

    // MARK: Download

    struct Package {
        let fontFiles: [URL]
        let notes: [(name: String, text: String)]
    }

    private static func cacheDir(for key: String) -> URL {
        Paths.caches.appendingPathComponent("dafont", isDirectory: true).appendingPathComponent(key, isDirectory: true)
    }

    /// Downloads and extracts a font's zip into the cache (not installed yet).
    static func fetchPackage(key: String) async throws -> Package {
        let fm = FileManager.default
        let dir = cacheDir(for: key)
        let extracted = dir.appendingPathComponent("files", isDirectory: true)

        if !fm.fileExists(atPath: extracted.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = URL(string: "https://dl.dafont.com/dl/?f=\(key)")!
            let data = try await HTTP.data(url, userAgent: HTTP.dafontUA, referer: "https://www.dafont.com/",
                                           cachePolicy: .reloadIgnoringLocalCacheData)
            let zip = dir.appendingPathComponent("font.zip")
            try data.write(to: zip, options: .atomic)
            let tmp = dir.appendingPathComponent("tmp-\(UUID().uuidString)", isDirectory: true)
            try await unzip(zip, to: tmp)
            // Some packages contain nested zips.
            if let nested = try? fm.subpathsOfDirectory(atPath: tmp.path).filter({ $0.lowercased().hasSuffix(".zip") }) {
                for sub in nested {
                    let z = tmp.appendingPathComponent(sub)
                    try? await unzip(z, to: z.deletingPathExtension())
                }
            }
            try? fm.removeItem(at: zip)
            try fm.moveItem(at: tmp, to: extracted)
        }

        let subpaths = (try? fm.subpathsOfDirectory(atPath: extracted.path)) ?? []
        let fonts = fontSubpaths(subpaths).map { extracted.appendingPathComponent($0) }
        var notes: [(String, String)] = []
        for sub in subpaths.sorted() where !isArchiveJunk(sub) {
            let url = extracted.appendingPathComponent(sub)
            let ext = url.pathExtension.lowercased()
            if ext == "txt" || ext == "md", let data = try? Data(contentsOf: url), data.count < 200_000 {
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { notes.append(((sub as NSString).lastPathComponent, trimmed)) }
            }
        }
        if fonts.isEmpty { throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "The download didn’t contain any font files."]) }
        return Package(fontFiles: fonts, notes: notes)
    }

    /// macOS resource-fork leftovers that zips often carry (`__MACOSX/`, `._Name.ttf`).
    static func isArchiveJunk(_ subpath: String) -> Bool {
        subpath.lowercased().contains("__macosx") || (subpath as NSString).lastPathComponent.hasPrefix("._")
    }

    /// Chooses which extracted files to install, given paths relative to the extraction folder:
    /// font files only, no archive junk, and OTF over TTF when both exist with the same name.
    /// Sorted by file name.
    static func fontSubpaths(_ subpaths: [String]) -> [String] {
        let fonts = subpaths.sorted().filter {
            !isArchiveJunk($0) && Paths.fontExtensions.contains(($0 as NSString).pathExtension.lowercased())
        }
        // Prefer OTF over TTF duplicates of the same name to avoid installing two copies.
        let byStem = Dictionary(grouping: fonts) {
            (($0 as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
        }
        return byStem.values.compactMap { group in
            group.first { ($0 as NSString).pathExtension.lowercased() == "otf" } ?? group.first
        }.sorted { ($0 as NSString).lastPathComponent < ($1 as NSString).lastPathComponent }
    }

    /// Unpacks a zip with `/usr/bin/ditto`. Also used by Fontshare.
    static func unzip(_ zip: URL, to dest: URL) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", zip.path, dest.path]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                if proc.terminationStatus == 0 { cont.resume() }
                else { cont.resume(throwing: CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "Couldn’t unpack the font archive."])) }
            }
            do { try p.run() } catch { cont.resume(throwing: error) }
        }
    }
}
