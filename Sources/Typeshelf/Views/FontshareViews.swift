import CoreText
import SwiftUI

struct FontshareBrowseView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var fontshare = model.fontshare
        let results = fontshare.results

        List(selection: $model.selectedID) {
            ForEach(results) { item in
                FontRow(item: item).tag(item.id)
            }
        }
        .listStyle(.inset)
        .overlay {
            switch fontshare.state {
            case .loading where results.isEmpty, .idle where results.isEmpty:
                ProgressView("Loading Fontshare…")
            case let .failed(msg) where results.isEmpty:
                ContentUnavailableView {
                    Label("Couldn’t Load Fontshare", systemImage: "wifi.exclamationmark")
                } description: { Text(msg) } actions: {
                    Button("Try Again") { Task { await fontshare.load(force: true) } }
                }
            case .loaded where results.isEmpty:
                ContentUnavailableView.search(text: fontshare.query)
            default:
                EmptyView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PreviewBar()
                Picker("Category", selection: $fontshare.category) {
                    Text("All").tag(String?.none)
                    ForEach(Fontshare.categories, id: \.self) { c in
                        Text(c == "Handwritten" ? "Hand" : c).tag(String?.some(c))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.bottom, 9)
                Divider()
            }
            .background(.bar)
        }
        .searchable(text: $fontshare.query, prompt: "Search families, designers or tags")
        .toolbar {
            ToolbarItem {
                Picker("Sort", selection: $fontshare.sort) {
                    ForEach(GoogleSort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Sort order")
            }
        }
        .navigationTitle("Fontshare")
        .navigationSubtitle(fontshare.state == .loaded ? "\(results.count) families" : "")
        .task { await fontshare.loadIfNeeded() }
    }
}

/// Renders the family's default style, downloaded once as WOFF into the preview cache.
/// The whole face is loaded (Fontshare has no subsetting API), so changing the text needs no refetch.
struct FontshareLivePreview: View {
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
        .task(id: item.id) {
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            let item = item
            if let d = await PreviewCache.shared.descriptor(key: item.id, load: {
                await Fontshare.previewDescriptor(for: item)
            }) {
                descriptor = d
            }
        }
    }
}

/// About text, tags and license details shown under the previews in the detail pane.
struct FontshareInfoSection: View {
    let item: FontItem

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let license = Fontshare.license(named: item.license) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("License")
                    HStack(spacing: 8) {
                        LicenseBadge(license: license.name)
                        Link(destination: license.url) {
                            Label("Read the license", systemImage: "arrow.up.right.square")
                        }
                        .font(.callout)
                    }
                    Text(license.summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !item.tags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Tags")
                    Text(item.tags.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if let summary = item.summary {
                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("About")
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
