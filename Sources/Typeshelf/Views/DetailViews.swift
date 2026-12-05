import AppKit
import SwiftUI

private let waterfallSizes: [CGFloat] = [12, 16, 24, 36, 48, 64]
private let characterSet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ\nabcdefghijklmnopqrstuvwxyz\n0123456789 !?&@#$%*(){}[]"

struct FontDetailView: View {
    let item: FontItem
    @Environment(AppModel.self) private var model
    @State private var faces: [FontFace] = []
    @State private var notes: [(name: String, text: String)] = []
    @State private var state: LoadState = .idle

    var body: some View {
        let text = model.text(for: item)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                switch state {
                case .loading, .idle:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(item.source == .dafont ? "Downloading preview…" : "Loading styles…")
                            .foregroundStyle(.secondary)
                    }
                case let .failed(msg):
                    VStack(alignment: .leading, spacing: 8) {
                        Label(msg, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        Button("Try Again") { Task { await load() } }
                    }
                case .loaded:
                    if let primary = faces.first(where: { !$0.italic && ($0.style == "Regular" || $0.weight == 0) }) ?? faces.first {
                        FacesSection(title: faces.count == 1 ? "Style" : "Styles (\(faces.count))", faces: faces,
                                     text: text, size: model.previewSize)
                        WaterfallSection(face: primary, text: text)
                        CharactersSection(face: primary)
                    }
                    if !notes.isEmpty { NotesSection(notes: notes) }
                    if item.source == .fontshare { FontshareInfoSection(item: item) }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A local font reloads when its files change, such as when the first scan finishes.
        .task(id: [item.id] + (localFamily?.files.map(\.path) ?? [])) { await load() }
    }

    private var localFamily: InstalledFamily? {
        item.source == .other ? model.library.installedFamily(named: item.name) : nil
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                SourceBadge(source: item.source)
                if let license = item.license { LicenseBadge(license: license) }
            }
            Text(item.name)
                .font(.system(size: 28, weight: .semibold))
                .textSelection(.enabled)
            if !item.metaLine.isEmpty {
                Text(item.metaLine).foregroundStyle(.secondary)
            }
            if let downloads = item.downloads {
                Text(downloads).font(.caption).foregroundStyle(.tertiary)
            }
            if let url = item.webURL {
                Link(destination: url) {
                    Label("View on \(item.source.label)", systemImage: "arrow.up.right.square")
                }
                .font(.callout)
            }
            // The detail column can be too narrow for both side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { actions }
                VStack(alignment: .leading, spacing: 8) { actions }
            }
            .padding(.top, 6)
            if item.source == .dafont, let license = item.license?.lowercased(),
               license.contains("personal") || license.contains("demo") || license.contains("shareware") {
                Label("Check the author’s license before using this font commercially.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        InstallButton(item: item, compact: false)
        let count = model.projects.projects(containing: item.id).count
        AddToProjectMenu(items: [item], model: model) {
            Label(count == 0 ? "Add to Project" : "In \(count) Project\(count == 1 ? "" : "s")",
                  systemImage: "square.grid.2x2")
        }
        .controlSize(.large)
        .fixedSize()
    }

    private func load() async {
        state = .loading
        do {
            switch item.source {
            case .google:
                faces = try await GoogleFonts.faces(for: item)
            case .dafont:
                let pkg = try await Dafont.fetchPackage(key: item.key)
                faces = FontLoader.faces(from: pkg.fontFiles)
                notes = pkg.notes
            case .fontshare:
                faces = try await Fontshare.faces(for: item)
            case .other:
                guard let family = localFamily else {
                    faces = []
                    state = model.library.scanning ? .loading : .failed("This font is no longer installed.")
                    return
                }
                faces = FontLoader.faces(from: family.files).filter { family.matches($0.family) }
            }
            if Task.isCancelled { return }
            state = faces.isEmpty ? .failed("No previewable styles found.") : .loaded
        } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
        }
    }
}

struct InstalledDetailView: View {
    let family: InstalledFamily
    @Environment(AppModel.self) private var model
    @State private var faces: [FontFace] = []
    @State private var confirmRemove = false

    var body: some View {
        let text = model.previewText.isEmpty ? family.family : model.previewText
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    SourceBadge(source: family.source)
                    Text(family.family)
                        .font(.system(size: 28, weight: .semibold))
                        .textSelection(.enabled)
                    Text(subtitle).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("Remove", role: .destructive) { confirmRemove = true }
                            .controlSize(.large)
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting(family.files)
                        }
                        .controlSize(.large)
                    }
                    .padding(.top, 4)
                }
                if let primary = faces.first(where: { !$0.italic && $0.style == "Regular" }) ?? faces.first {
                    FacesSection(title: faces.count == 1 ? "Style" : "Styles (\(faces.count))", faces: faces,
                                 text: text, size: model.previewSize)
                    WaterfallSection(face: primary, text: text)
                    CharactersSection(face: primary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle("Files")
                    ForEach(family.files, id: \.self) { url in
                        Text(url.lastPathComponent)
                            .font(.callout.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: family.id) {
            faces = FontLoader.faces(from: family.files).filter { family.matches($0.family) }
        }
        .confirmationDialog("Remove \(family.family)?", isPresented: $confirmRemove) {
            Button("Move to Trash", role: .destructive) {
                Task { await model.library.remove(families: [family]) }
            }
        } message: {
            Text("\(family.files.count) file(s) will be moved to the Trash. Apps that are already open may keep using the font until they’re restarted.")
        }
    }

    private var subtitle: String {
        var parts = ["\(family.styles.count) style\(family.styles.count == 1 ? "" : "s")"]
        if let date = family.installedAt {
            parts.append("installed \(date.formatted(date: .abbreviated, time: .omitted))")
        }
        return parts.joined(separator: " · ")
    }
}

struct MultiSelectionView: View {
    let families: [InstalledFamily]
    @Environment(AppModel.self) private var model
    @State private var confirmRemove = false

    var body: some View {
        ContentUnavailableView {
            Label("\(families.count) Families Selected", systemImage: "textformat")
        } description: {
            Text(families.map(\.family).prefix(6).joined(separator: ", ") + (families.count > 6 ? "…" : ""))
        } actions: {
            Button("Remove \(families.count) Families", role: .destructive) { confirmRemove = true }
        }
        .confirmationDialog("Remove \(families.count) font families?", isPresented: $confirmRemove) {
            Button("Move to Trash", role: .destructive) {
                Task { await model.library.remove(families: families) }
            }
        } message: {
            Text("The font files are moved to the Trash, so you can restore them if needed.")
        }
    }
}

// MARK: Sections

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .tracking(0.6)
    }
}

struct FacesSection: View {
    let title: String
    let faces: [FontFace]
    let text: String
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionTitle(title)
            ForEach(faces) { face in
                VStack(alignment: .leading, spacing: 4) {
                    Text(face.style)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(text)
                        .font(face.font(size: size))
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
            }
        }
    }
}

struct WaterfallSection: View {
    let face: FontFace
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Sizes")
            ForEach(waterfallSizes, id: \.self) { size in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(Int(size))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(width: 22, alignment: .trailing)
                    Text(text)
                        .font(face.font(size: size))
                        .lineLimit(1)
                }
            }
        }
    }
}

struct CharactersSection: View {
    let face: FontFace

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Characters")
            Text(characterSet)
                .font(face.font(size: 26))
                .lineSpacing(6)
                .textSelection(.enabled)
        }
    }
}

struct NotesSection: View {
    let notes: [(name: String, text: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Included Notes & License")
            ForEach(notes.indices, id: \.self) { i in
                DisclosureGroup(notes[i].name) {
                    Text(notes[i].text)
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
            }
        }
    }
}
