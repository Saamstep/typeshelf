import AppKit
import CoreText
import SwiftUI

struct FontPreview: View {
    let item: FontItem
    let text: String
    let size: CGFloat

    var body: some View {
        switch item.source {
        case .google: GoogleLivePreview(item: item, text: text, size: size)
        case .dafont: DafontImagePreview(item: item, text: text, size: size)
        case .fontshare: FontshareLivePreview(item: item, text: text, size: size)
        case .other: InstalledLivePreview(item: item, text: text, size: size)
        }
    }
}

/// Renders the actual font using a tiny subset downloaded just for this text.
struct GoogleLivePreview: View {
    let item: FontItem
    let text: String
    let size: CGFloat
    @State private var descriptor: CTFontDescriptor?

    var body: some View {
        Group {
            if let descriptor {
                Text(text).font(Font(CTFontCreateWithFontDescriptor(descriptor, size, nil)))
            } else {
                Text(text).font(.system(size: size)).foregroundStyle(.quaternary)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(item.id)|\(text)") {
            // Small debounce so fast scrolling/typing doesn't fire a request per keystroke.
            try? await Task.sleep(for: .milliseconds(descriptor == nil ? 60 : 250))
            guard !Task.isCancelled else { return }
            let item = item, text = text
            if let d = await PreviewCache.shared.descriptor(key: "\(item.key)|\(text)", load: {
                await GoogleFonts.previewDescriptor(for: item, text: text)
            }) {
                descriptor = d
            }
        }
    }
}

/// Renders a local font from its files in ~/Library/Fonts, greyed out if it's no longer installed.
struct InstalledLivePreview: View {
    let item: FontItem
    let text: String
    let size: CGFloat
    @Environment(AppModel.self) private var model
    @State private var descriptor: CTFontDescriptor?

    var body: some View {
        let family = model.library.installedFamily(named: item.name)
        Group {
            if let descriptor, family != nil {
                Text(text).font(Font(CTFontCreateWithFontDescriptor(descriptor, size, nil)))
            } else {
                Text(text).font(.system(size: size)).foregroundStyle(.quaternary)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(family == nil && !model.library.scanning ? "\(item.name) is no longer installed" : "")
        .task(id: family) {
            descriptor = await Task.detached(priority: .utility) { family?.previewDescriptor() }.value
        }
    }
}

/// Dafont renders previews server-side; we tint them so they read correctly in dark mode.
struct DafontImagePreview: View {
    let item: FontItem
    let text: String
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        let url = item.dafontPreviewURL(text: text)
        ZStack(alignment: .leading) {
            if let image {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(url?.path.contains("bitmap") == true ? .none : .high)
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.primary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: size * 1.35, alignment: .leading)
        .frame(height: size * 1.35)
        .clipped()
        .task(id: url) {
            guard let url else { return }
            try? await Task.sleep(for: .milliseconds(image == nil ? 30 : 250))
            guard !Task.isCancelled else { return }
            if let img = await PreviewCache.shared.image(url: url, load: { await Dafont.previewImage(url) }) {
                image = img
            }
        }
    }
}

struct InstallButton: View {
    let item: FontItem
    var compact = true
    @Environment(AppModel.self) private var model
    @AppStorage("preferStatic") private var preferStatic = false
    @State private var confirmRemove = false

    var body: some View {
        // Local fonts have no source to install from.
        if item.source != .other { button }
    }

    private var button: some View {
        let library = model.library
        return Group {
            switch library.state(of: item) {
            case .working:
                if compact {
                    ProgressView().controlSize(.small)
                } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Installing…") }
                }
            case .installed:
                if compact {
                    Menu {
                        Button("Remove from Mac", role: .destructive) { Task { await library.remove(item: item) } }
                    } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.green)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Installed — click to remove")
                } else {
                    HStack(spacing: 10) {
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout.weight(.medium))
                        Button("Remove", role: .destructive) { confirmRemove = true }
                            .controlSize(.large)
                    }
                }
            case .onSystem:
                if compact {
                    Image(systemName: "checkmark.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .help("Already available on this Mac")
                } else {
                    HStack(spacing: 12) {
                        Label("Already on this Mac", systemImage: "checkmark.circle")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Button("Install Anyway") { install() }
                            .fixedSize()
                            .help("Another copy of this family is already available (installed some other way).")
                    }
                }
            case .notInstalled:
                if compact {
                    Button(action: install) {
                        Image(systemName: "arrow.down.circle")
                            .font(.title2)
                    }
                    .buttonStyle(.borderless)
                    .help("Install \(item.name)")
                } else {
                    Button(action: install) {
                        Label("Install", systemImage: "arrow.down.circle.fill")
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .frame(minWidth: compact ? 28 : nil)
        .confirmationDialog("Remove \(item.name)?", isPresented: $confirmRemove) {
            Button("Move to Trash", role: .destructive) { Task { await library.remove(item: item) } }
        } message: {
            Text("The font files are moved to the Trash. Apps that are already open may keep using the font until they’re restarted.")
        }
    }

    private func install() {
        Task { await model.library.install(item, preferStatic: preferStatic) }
    }
}
