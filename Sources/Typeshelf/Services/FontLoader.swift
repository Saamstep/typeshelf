import AppKit
import CoreText
import SwiftUI

/// One renderable face (style) of a font, loaded in-memory for previewing.
struct FontFace: Identifiable {
    let id: String
    let descriptor: CTFontDescriptor
    let family: String
    let style: String
    let weight: Double
    let italic: Bool

    init(descriptor: CTFontDescriptor, id: String? = nil, styleOverride: String? = nil) {
        self.descriptor = descriptor
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        let ps = CTFontCopyPostScriptName(font) as String
        self.id = id ?? ps
        family = CTFontCopyFamilyName(font) as String
        style = styleOverride ?? (CTFontCopyName(font, kCTFontStyleNameKey) as String? ?? "Regular")
        let traits = CTFontCopyTraits(font) as NSDictionary
        weight = (traits[kCTFontWeightTrait] as? NSNumber)?.doubleValue ?? 0
        let symbolic = (traits[kCTFontSymbolicTrait] as? NSNumber)?.uint32Value ?? 0
        italic = symbolic & CTFontSymbolicTraits.traitItalic.rawValue != 0
    }

    func font(size: CGFloat) -> Font {
        Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }
}

enum FontLoader {
    static func descriptors(from data: Data) -> [CTFontDescriptor] {
        (CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor]) ?? []
    }

    static func descriptors(from url: URL) -> [CTFontDescriptor] {
        (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
    }

    static func faces(from urls: [URL]) -> [FontFace] {
        urls.flatMap { url in
            descriptors(from: url).enumerated().map { i, d in
                FontFace(descriptor: d, id: "\(url.path)#\(i)")
            }
        }
        .sorted { ($0.family, $0.italic ? 1 : 0, $0.weight) < ($1.family, $1.italic ? 1 : 0, $1.weight) }
    }
}

/// NSImage isn't Sendable in pre-macOS 26 SDKs. Preview images are never mutated
/// after loading, so handing them between tasks is safe.
private struct SendableImage: @unchecked Sendable { let image: NSImage }

/// Small in-memory caches so scrolling back through lists doesn't refetch.
@MainActor
final class PreviewCache {
    static let shared = PreviewCache()

    private var descriptors: [String: CTFontDescriptor] = [:]
    private var images: [URL: NSImage] = [:]
    private var inflight: [String: Task<CTFontDescriptor?, Never>] = [:]
    private var imageInflight: [URL: Task<SendableImage?, Never>] = [:]

    func descriptor(key: String, load: @escaping @Sendable () async -> CTFontDescriptor?) async -> CTFontDescriptor? {
        if let d = descriptors[key] { return d }
        if let t = inflight[key] { return await t.value }
        let task = Task { await load() }
        inflight[key] = task
        let d = await task.value
        inflight[key] = nil
        if let d {
            if descriptors.count > 600 { descriptors.removeAll(keepingCapacity: true) }
            descriptors[key] = d
        }
        return d
    }

    func image(url: URL, load: @escaping @Sendable () async -> NSImage?) async -> NSImage? {
        if let i = images[url] { return i }
        if let t = imageInflight[url] { return await t.value?.image }
        // Detached so the non-Sendable result is wrapped before it crosses to the main actor.
        let task = Task.detached { await load().map { SendableImage(image: $0) } }
        imageInflight[url] = task
        let img = await task.value?.image
        imageInflight[url] = nil
        if let img {
            if images.count > 400 { images.removeAll(keepingCapacity: true) }
            images[url] = img
        }
        return img
    }
}
