import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Natural-language font search. Uses the on-device Apple Intelligence model (Foundation Models) when it's
/// available and falls back to `KeywordSearchParser` otherwise. It only produces filters and never installs anything.
enum SmartSearch {
    struct Status: Equatable {
        let usesAppleIntelligence: Bool
        let note: String
    }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return Status(usesAppleIntelligence: true, note: "Runs on-device with Apple Intelligence.")
            case let .unavailable(reason):
                let why = switch reason {
                case .deviceNotEligible: "This Mac doesn’t support Apple Intelligence"
                case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in System Settings for smarter results"
                case .modelNotReady: "Apple Intelligence is still downloading"
                @unknown default: "Apple Intelligence isn’t available"
                }
                return Status(usesAppleIntelligence: false, note: "\(why). Using keyword matching.")
            }
        }
        #endif
        return Status(usesAppleIntelligence: false,
                      note: "Apple Intelligence needs macOS 26 or later. Using keyword matching.")
    }

    /// Turns a description into a search plan. Never throws: model errors fall back to keyword matching.
    /// `catalog` (the Google or Fontshare catalog, if loaded) is used to relax filters that would match nothing.
    static func plan(for text: String, catalog: [FontItem]) async -> SearchPlan {
        var plan: SearchPlan
        #if canImport(FoundationModels)
        if #available(macOS 26, *), SystemLanguageModel.default.isAvailable {
            do {
                plan = try await IntelligentInterpreter.plan(for: text, catalog: catalog)
            } catch {
                plan = KeywordSearchParser.parse(text)
                plan.fallbackReason = "Apple Intelligence couldn’t interpret that, so keyword matching was used."
            }
        } else {
            plan = KeywordSearchParser.parse(text)
            plan.fallbackReason = status.note
        }
        #else
        plan = KeywordSearchParser.parse(text)
        plan.fallbackReason = status.note
        #endif
        return finalize(plan, catalog: catalog)
    }

    /// Relaxes over-specific filters against the catalog and records what was dropped.
    static func finalize(_ plan: SearchPlan, catalog: [FontItem]) -> SearchPlan {
        var plan = plan
        let (relaxed, dropped) = plan.filter.relaxed(toMatch: catalog)
        if !dropped.isEmpty {
            plan.filter = relaxed
            plan.notes.append("Dropped \(dropped.map(\.label).joined(separator: ", ")) to find matches")
        }
        return plan
    }
}

extension GoogleBrowser {
    func apply(_ plan: SearchPlan) {
        filter = plan.filter
        query = plan.nameQuery
        if let sort = plan.sort { self.sort = sort }
        interpretation = plan
    }
}

extension FontshareBrowser {
    func apply(_ plan: SearchPlan) {
        filter = plan.filter
        query = plan.nameQuery
        if let sort = plan.sort { self.sort = sort }
        interpretation = plan
    }
}

extension DafontBrowser {
    func apply(_ plan: SearchPlan) async {
        interpretation = plan
        guard let listing = DafontMapping.listing(for: plan) else { return }
        if case let .search(q) = listing { query = q } else { query = "" }
        await show(listing)
    }
}

#if canImport(FoundationModels)

/// What the on-device model decides: the judgement calls that keyword matching can't make (which types suit
/// a mood or use case, which Dafont theme fits, and a short summary). Explicit style words (weight, width,
/// italics, …) are parsed deterministically, because the small model tends to add constraints nobody asked for.
@available(macOS 26, *)
@Generable(description: "How to search for fonts that match a description")
struct GeneratedPlan {
    @Guide(description: "The one or two font types that best fit the description.",
           .count(1...2), .element(.anyOf(FontKind.allCases.map(\.rawValue))))
    var types: [String]

    @Guide(description: "A font family the description mentions by name, otherwise empty.")
    var familyName: String

    @Guide(description: "The Dafont theme that fits a themed request (horror, western, christmas, pixel art, graffiti, sci-fi…). none for plain or general requests.",
           .anyOf(["none"] + DafontMapping.themeNames))
    var dafontTheme: String

    @Guide(description: "At most 8 words describing the fonts to show, without repeating the request. Example: Classic serifs with italic styles")
    var summary: String
}

@available(macOS 26, *)
enum IntelligentInterpreter {
    static let instructions = """
    You help someone find typefaces in a font browser. Read their description and choose font types.
    Types: sans (sans serif), serif, slab (slab serif), display (decorative, headline, poster), \
    handwriting (script, calligraphy, brush), monospace (code, terminal), symbols (dingbats, icons).
    Typical choices: elegant, editorial or wedding → serif or handwriting; code → monospace; \
    modern, clean, friendly or UI → sans; playful, retro, spooky or themed → display; signature → handwriting.
    """

    static func plan(for text: String, catalog: [FontItem]) async throws -> SearchPlan {
        let session = LanguageModelSession(instructions: instructions)
        // The macOS 27 SDK (Swift 6.4 / Xcode 27) renamed `sampling:` to `samplingMode:` and deprecated the old
        // label; the macOS 26 SDK (Xcode 26, used by CI) only has `sampling:`.
        #if compiler(>=6.4)
        let options = GenerationOptions(samplingMode: .greedy)
        #else
        let options = GenerationOptions(sampling: .greedy)
        #endif
        let response = try await session.respond(to: text, generating: GeneratedPlan.self, options: options)
        return merge(response.content, keywords: KeywordSearchParser.parse(text), request: text, catalog: catalog)
    }

    /// Combines the model's judgement with the deterministic parse. Explicit words always win.
    static func merge(_ g: GeneratedPlan, keywords: SearchPlan, request text: String, catalog: [FontItem]) -> SearchPlan {
        var plan = keywords
        plan.engine = .appleIntelligence
        plan.fallbackReason = nil
        let modelKinds = Set(g.types.compactMap(FontKind.init(rawValue:)))
        if !KeywordSearchParser.hasExplicitKind(text) { plan.filter.kinds = modelKinds }

        // Only search by name when the request contains a real family name.
        let name = g.familyName.trimmingCharacters(in: .whitespacesAndNewlines)
        if plan.nameQuery.isEmpty, !name.isEmpty, text.localizedCaseInsensitiveContains(name),
           catalog.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            plan.nameQuery = name
        }

        // Keyword themes are reliable; the model's theme is only used for themed (non-basic) requests.
        let basic: Set<FontKind> = [.sans, .serif, .slab, .monospace]
        if plan.dafontListing == nil, plan.filter.kinds.isDisjoint(with: basic) {
            plan.dafontListing = DafontMapping.theme(named: g.dafontTheme)
        }

        let summary = g.summary.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let echoes = summary.caseInsensitiveCompare(text.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        plan.summary = echoes ? "" : summary
        // Mood-based type guesses are the model's call here, not the keyword parser's.
        plan.notes.removeAll { $0 == "Type guessed from the mood" }
        return plan
    }
}

#endif
