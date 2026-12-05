import Foundation

enum FontSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case google, dafont, fontshare, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .google: "Google Fonts"
        case .dafont: "Dafont"
        case .fontshare: "Fontshare"
        case .other: "Other"
        }
    }
}

/// A font family that can be browsed, previewed and installed.
struct FontItem: Identifiable, Hashable, Sendable {
    let source: FontSource
    /// Google: family name. Dafont: download key (the `f=` value). Fontshare: slug.
    let key: String
    let name: String
    var category: String = ""
    var author: String?
    var license: String?
    var styleCount: Int?
    /// Type/style traits used by `FontFilter` (filled in for Google Fonts).
    var traits = FontTraits()

    // Google Fonts
    var variants: [String] = []
    var popularity = Int.max
    var trending = Int.max
    var dateAdded = ""
    var byteSize = 0

    // Dafont
    var pageSlug: String?
    var downloads: String?
    var previewTemplate: URL?

    // Fontshare
    var fontshareStyles: [FontshareStyle] = []
    var summary: String?
    var tags: [String] = []

    var id: String { "\(source.rawValue):\(key)" }

    var webURL: URL? {
        switch source {
        case .google:
            let name = key.replacingOccurrences(of: " ", with: "+")
            return URL(string: "https://fonts.google.com/specimen/\(name)")
        case .dafont:
            return pageSlug.flatMap { URL(string: "https://www.dafont.com/\($0).font") }
        case .fontshare:
            return URL(string: "https://www.fontshare.com/fonts/\(Fontshare.safeComponent(key))")
        case .other:
            return nil
        }
    }

    var metaLine: String {
        var parts: [String] = []
        if !category.isEmpty { parts.append(category) }
        if let styleCount, styleCount > 0 { parts.append(styleCount == 1 ? "1 style" : "\(styleCount) styles") }
        if let author, !author.isEmpty { parts.append(author) }
        return parts.joined(separator: " · ")
    }

    /// Dafont preview image URL with custom text substituted in.
    func dafontPreviewURL(text: String) -> URL? {
        guard let template = previewTemplate,
              var comps = URLComponents(url: template, resolvingAgainstBaseURL: false) else { return nil }
        guard comps.queryItems?.contains(where: { $0.name == "text" }) == true else { return template }
        comps.queryItems = comps.queryItems?.map { $0.name == "text" ? URLQueryItem(name: "text", value: text) : $0 }
        return comps.url
    }
}

enum LoadState: Equatable {
    case idle, loading, loaded
    case failed(String)
}

enum WeightName {
    static func name(for weight: Int, italic: Bool) -> String {
        let base: String = switch weight {
        case ..<150: "Thin"
        case ..<250: "ExtraLight"
        case ..<350: "Light"
        case ..<450: "Regular"
        case ..<550: "Medium"
        case ..<650: "SemiBold"
        case ..<750: "Bold"
        case ..<850: "ExtraBold"
        default: "Black"
        }
        if italic { return base == "Regular" ? "Italic" : "\(base) Italic" }
        return base
    }
}

extension String {
    func firstMatch(_ pattern: String, group: Int = 1, options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              m.numberOfRanges > group,
              let r = Range(m.range(at: group), in: self) else { return nil }
        return String(self[r])
    }

    func allMatches(_ pattern: String, options: NSRegularExpression.Options = [.dotMatchesLineSeparators]) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return re.matches(in: self, range: NSRange(startIndex..., in: self)).map { m in
            (0..<m.numberOfRanges).map { i in
                Range(m.range(at: i), in: self).map { String(self[$0]) } ?? ""
            }
        }
    }

    var htmlDecoded: String {
        guard contains("&") else { return self }
        var s = self
        let named = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (k, v) in named { s = s.replacingOccurrences(of: k, with: v) }
        for m in s.allMatches("&#(x?)([0-9a-fA-F]+);") {
            let radix = m[1].isEmpty ? 10 : 16
            if let code = UInt32(m[2], radix: radix), let scalar = Unicode.Scalar(code) {
                s = s.replacingOccurrences(of: m[0], with: String(Character(scalar)))
            }
        }
        return s
    }

    var strippingTags: String {
        replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }
}

enum Paths {
    static let fonts: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Fonts", isDirectory: true)

    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Typeshelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let caches: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Typeshelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc", "dfont"]
}
