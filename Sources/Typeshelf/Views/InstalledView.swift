import AppKit
import CoreText
import SwiftUI

struct InstalledView: View {
    @Environment(AppModel.self) private var model
    @State private var filter: FontSource? = nil
    @State private var query = ""
    @State private var pendingRemoval: [InstalledFamily] = []

    var body: some View {
        @Bindable var model = model
        let library = model.library
        let list = library.installed.filter { fam in
            (filter == nil || fam.source == filter) &&
                (query.isEmpty || fam.family.localizedCaseInsensitiveContains(query))
        }

        List(selection: $model.selectedInstalled) {
            ForEach(list) { family in
                InstalledRow(family: family)
                    .tag(family.id)
                    .contextMenu {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(family.files) }
                        Divider()
                        Button("Remove…", role: .destructive) { pendingRemoval = targets(clicked: family, in: list) }
                    }
            }
        }
        .listStyle(.inset)
        .onDeleteCommand { pendingRemoval = list.filter { model.selectedInstalled.contains($0.id) } }
        .overlay {
            if list.isEmpty {
                if library.scanning {
                    ProgressView()
                } else if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ContentUnavailableView("No Fonts Here", systemImage: "textformat",
                                           description: Text("Fonts you install from Google Fonts, Dafont or Fontshare show up here."))
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PreviewBar()
                Picker("Source", selection: $filter) {
                    Text("All").tag(FontSource?.none)
                    ForEach(FontSource.allCases) { Text($0.label).tag(FontSource?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.bottom, 9)
                Divider()
            }
            .background(.bar)
        }
        .searchable(text: $query, prompt: "Filter installed fonts")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    pendingRemoval = list.filter { model.selectedInstalled.contains($0.id) }
                } label: {
                    Label("Remove", systemImage: "trash")
                }
                .disabled(model.selectedInstalled.isEmpty)
                .help("Remove selected fonts")

                Button {
                    Task { await library.rescan() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .help("Rescan ~/Library/Fonts")

                Menu {
                    BackupMenuItems()
                } label: {
                    Label("Backup", systemImage: "externaldrive")
                }
                .help("Back up or restore your installed fonts")
            }
        }
        .navigationTitle("Installed")
        .navigationSubtitle("\(list.count) famil\(list.count == 1 ? "y" : "ies") in ~/Library/Fonts")
        .confirmationDialog(removalTitle, isPresented: Binding(get: { !pendingRemoval.isEmpty },
                                                               set: { if !$0 { pendingRemoval = [] } })) {
            Button("Move to Trash", role: .destructive) {
                let families = pendingRemoval
                pendingRemoval = []
                model.selectedInstalled = []
                Task { await library.remove(families: families) }
            }
        } message: {
            Text("The font files are moved to the Trash. Apps that are already open may keep using them until they’re restarted.")
        }
    }

    private var removalTitle: String {
        pendingRemoval.count == 1 ? "Remove \(pendingRemoval[0].family)?" : "Remove \(pendingRemoval.count) font families?"
    }

    /// Right-clicking inside a multi-selection acts on the whole selection, like Finder.
    private func targets(clicked: InstalledFamily, in list: [InstalledFamily]) -> [InstalledFamily] {
        if model.selectedInstalled.contains(clicked.id) {
            return list.filter { model.selectedInstalled.contains($0.id) }
        }
        return [clicked]
    }
}

struct InstalledRow: View {
    let family: InstalledFamily
    @Environment(AppModel.self) private var model
    @State private var descriptor: CTFontDescriptor?

    var body: some View {
        let text = model.previewText.isEmpty ? family.family : model.previewText
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(family.family)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                SourceBadge(source: family.source)
            }
            Text("\(family.styles.count) style\(family.styles.count == 1 ? "" : "s") · \(family.files.count) file\(family.files.count == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Group {
                if let descriptor {
                    Text(text).font(Font(CTFontCreateWithFontDescriptor(descriptor, model.previewSize, nil)))
                } else {
                    Text(text).font(.system(size: model.previewSize)).foregroundStyle(.quaternary)
                }
            }
            .lineLimit(1)
            .padding(.top, 4)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: family) {
            let family = family
            descriptor = await Task.detached(priority: .utility) {
                let faces = family.files.flatMap { FontLoader.descriptors(from: $0) }.filter {
                    family.matches((CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String) ?? "")
                }
                return faces.first {
                    (CTFontDescriptorCopyAttribute($0, kCTFontStyleNameAttribute) as? String) == "Regular"
                } ?? faces.first
            }.value
        }
    }
}
