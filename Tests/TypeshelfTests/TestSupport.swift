import Foundation
@testable import Typeshelf

enum Fixture {
    static func url(_ name: String) throws -> URL {
        let ns = name as NSString
        guard let url = Bundle.module.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension,
                                          subdirectory: "Fixtures") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name])
        }
        return url
    }

    static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }
    static func string(_ name: String) throws -> String { try String(contentsOf: url(name), encoding: .utf8) }
}

/// A fresh directory under the system temp folder, removed when the value is deinitialized.
final class TempDir {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("TypeshelfTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func file(_ path: String) -> URL { url.appendingPathComponent(path) }
}

extension FontItem {
    static func google(_ name: String, category: String = "Sans Serif", author: String? = nil,
                       popularity: Int = .max, trending: Int = .max, dateAdded: String = "") -> FontItem {
        var item = FontItem(source: .google, key: name, name: name)
        item.category = category
        item.author = author
        item.popularity = popularity
        item.trending = trending
        item.dateAdded = dateAdded
        item.traits = .google(name: name, category: category, stroke: nil, classifications: [],
                              variants: [], axes: [], thickness: nil, width: nil)
        return item
    }
}
