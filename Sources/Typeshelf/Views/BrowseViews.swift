import SwiftUI

struct GoogleBrowseView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var google = model.google
        let results = google.results

        List(selection: $model.selectedID) {
            ForEach(results) { item in
                FontRow(item: item).tag(item.id)
            }
        }
        .listStyle(.inset)
        .overlay {
            switch google.state {
            case .loading where results.isEmpty:
                ProgressView("Loading Google Fonts…")
            case let .failed(msg) where results.isEmpty:
                ContentUnavailableView {
                    Label("Couldn’t Load Google Fonts", systemImage: "wifi.exclamationmark")
                } description: { Text(msg) } actions: {
                    Button("Try Again") { Task { await google.load(force: true) } }
                }
            case .loaded where results.isEmpty:
                ContentUnavailableView.search(text: google.query)
            default:
                EmptyView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PreviewBar()
                Picker("Category", selection: $google.category) {
                    Text("All").tag(String?.none)
                    ForEach(GoogleFonts.categories, id: \.self) { c in
                        Text(shortName(c)).tag(String?.some(c))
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
        .searchable(text: $google.query, prompt: "Search families or designers")
        .toolbar {
            ToolbarItem {
                Picker("Sort", selection: $google.sort) {
                    ForEach(GoogleSort.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Sort order")
            }
        }
        .navigationTitle("Google Fonts")
        .navigationSubtitle(google.state == .loaded ? "\(results.count) families" : "")
        .task { await google.loadIfNeeded() }
    }

    private func shortName(_ c: String) -> String {
        switch c {
        case "Sans Serif": "Sans"
        case "Handwriting": "Script"
        case "Monospace": "Mono"
        default: c
        }
    }
}

struct DafontBrowseView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var dafont = model.dafont

        List(selection: $model.selectedID) {
            ForEach(dafont.items) { item in
                FontRow(item: item)
                    .tag(item.id)
                    .onAppear {
                        if item.id == dafont.items.last?.id { Task { await dafont.loadMore() } }
                    }
            }
            if dafont.hasMore || dafont.state != .loaded, !dafont.items.isEmpty {
                LoadingFooter(state: dafont.state) { Task { await dafont.loadMore() } }
                    .selectionDisabled()
                    .onAppear { Task { await dafont.loadMore() } }
            }
        }
        .listStyle(.inset)
        .overlay {
            if dafont.items.isEmpty {
                switch dafont.state {
                case let .failed(msg):
                    ContentUnavailableView {
                        Label("Couldn’t Reach Dafont", systemImage: "wifi.exclamationmark")
                    } description: { Text(msg) } actions: {
                        Button("Try Again") { Task { await dafont.reload() } }
                    }
                case .loaded:
                    ContentUnavailableView("No Fonts Found", systemImage: "magnifyingglass")
                default:
                    ProgressView()
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PreviewBar()
                Divider()
            }
            .background(.bar)
        }
        .searchable(text: $dafont.query, prompt: "Search dafont")
        .onSubmit(of: .search) {
            let q = dafont.query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return }
            model.selectedID = nil
            Task { await dafont.show(.search(q)) }
        }
        .onChange(of: dafont.query) { _, new in
            if new.isEmpty, case .search = dafont.listing {
                Task { await dafont.show(.topToday) }
            }
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    listingButton(.topToday)
                    listingButton(.topAllTime)
                    listingButton(.newest)
                    listingButton(.bitmap)
                    Divider()
                    ForEach(Dafont.groups) { group in
                        Menu(group.name) {
                            ForEach(group.categories, id: \.id) { cat in
                                listingButton(.category(cat.id, "\(group.name) › \(cat.name)"), label: cat.name)
                            }
                        }
                    }
                } label: {
                    Label(dafont.listing.title, systemImage: "line.3.horizontal.decrease.circle")
                        .labelStyle(.titleAndIcon)
                }
                .help("Choose a dafont list or category")
            }
        }
        .navigationTitle("Dafont")
        .navigationSubtitle(dafont.listing.title)
        .task { await dafont.loadIfNeeded() }
    }

    private func listingButton(_ listing: DafontListing, label: String? = nil) -> some View {
        Button {
            model.selectedID = nil
            model.dafont.query = ""
            Task { await model.dafont.show(listing) }
        } label: {
            if model.dafont.listing == listing {
                Label(label ?? listing.title, systemImage: "checkmark")
            } else {
                Text(label ?? listing.title)
            }
        }
    }
}

struct FontRow: View {
    let item: FontItem
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if item.source == .dafont, let license = item.license {
                        LicenseBadge(license: license)
                    }
                }
                Text(item.metaLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                FontPreview(item: item, text: model.text(for: item), size: model.previewSize)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            InstallButton(item: item, compact: true)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
