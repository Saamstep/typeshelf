import Foundation

enum HTTPError: LocalizedError {
    case status(Int, URL)

    var errorDescription: String? {
        switch self {
        case let .status(code, url): "Request to \(url.host ?? "server") failed (HTTP \(code))."
        }
    }
}

enum HTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            directory: Paths.caches.appendingPathComponent("http", isDirectory: true)
        )
        config.timeoutIntervalForRequest = 30
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()

    /// Google's CSS API returns TrueType for simple user agents, which CoreText can load directly.
    static let googleUA = "Typeshelf/1.0"
    static let dafontUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Typeshelf/1.0"

    static func data(_ url: URL, userAgent: String = googleUA, referer: String? = nil,
                     cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url)
        }
        return data
    }

    static func string(_ url: URL, userAgent: String = googleUA) async throws -> String {
        let data = try await data(url, userAgent: userAgent)
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(decoding: data, as: UTF8.self)
    }
}
