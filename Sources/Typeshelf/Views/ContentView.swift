import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var library = model.library
        @Bindable var projects = model.projects
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
        } content: {
            Group {
                switch model.section ?? .google {
                case .google: GoogleBrowseView()
                case .dafont: DafontBrowseView()
                case .fontshare: FontshareBrowseView()
                case .installed: InstalledView()
                case let .project(id): ProjectBoardView(projectID: id).id(id)
                }
            }
            .navigationSplitViewColumnWidth(min: 400, ideal: 540)
        } detail: {
            DetailColumn()
                .navigationSplitViewColumnWidth(min: 360, ideal: 460)
        }
        .task { await model.library.rescan() }
        .backupPresenter()
        .alert("Something went wrong",
               isPresented: Binding(get: { library.lastError != nil || projects.lastError != nil },
                                    set: { if !$0 { library.lastError = nil; projects.lastError = nil } })) {
            Button("OK") {}
        } message: {
            Text([library.lastError, projects.lastError].compactMap { $0 }.joined(separator: "\n\n"))
        }
        .alert(promptTitle,
               isPresented: Binding(get: { model.projectPrompt != nil }, set: { if !$0 { model.projectPrompt = nil } }),
               presenting: model.projectPrompt) { prompt in
            TextField("Name", text: $model.projectPromptName)
            Button(prompt.confirmLabel) { model.confirmProjectPrompt(prompt) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var promptTitle: String {
        if case .rename = model.projectPrompt { return "Rename Project" }
        return "New Project"
    }
}

private extension ProjectPrompt {
    var confirmLabel: String {
        switch self {
        case .new: "Create"
        case .rename: "Rename"
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var pendingDeletion: FontProject?

    var body: some View {
        @Bindable var model = model
        List(selection: $model.section) {
            Section("Browse") {
                Label("Google Fonts", systemImage: "globe").tag(SidebarSection.google)
                Label("Dafont", systemImage: "paintbrush.pointed").tag(SidebarSection.dafont)
                Label("Fontshare", systemImage: "square.stack.3d.up").tag(SidebarSection.fontshare)
            }
            Section("Library") {
                Label("Installed", systemImage: "internaldrive")
                    .badge(model.library.installed.count)
                    .tag(SidebarSection.installed)
            }
            Section {
                ForEach(model.projects.all) { project in
                    Label(project.name, systemImage: "square.grid.2x2")
                        .badge(project.fontCount)
                        .tag(SidebarSection.project(project.id))
                        .contextMenu {
                            Button("Rename…") { model.promptRenameProject(project.id) }
                            Button("Delete…", role: .destructive) { pendingDeletion = project }
                        }
                }
            } header: {
                HStack {
                    Text("Projects")
                    Spacer()
                    Button { model.promptNewProject() } label: { Image(systemName: "plus") }
                        .buttonStyle(.borderless)
                        .help("New Project")
                        .accessibilityLabel("New Project")
                }
            }
        }
        .listStyle(.sidebar)
        .confirmationDialog("Delete \(pendingDeletion?.name ?? "project")?",
                            isPresented: Binding(get: { pendingDeletion != nil },
                                                 set: { if !$0 { pendingDeletion = nil } }),
                            presenting: pendingDeletion) { project in
            Button("Delete Project", role: .destructive) { model.deleteProject(project.id) }
        } message: { _ in
            Text("Only the board is deleted. No installed fonts are removed.")
        }
    }
}

struct DetailColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.section ?? .google {
        case .installed:
            let selected = model.library.installed.filter { model.selectedInstalled.contains($0.id) }
            if selected.count == 1, let family = selected.first {
                InstalledDetailView(family: family).id(family.id)
            } else if selected.count > 1 {
                MultiSelectionView(families: selected)
            } else {
                ContentUnavailableView("No Font Selected", systemImage: "textformat",
                                       description: Text("Select an installed family to see its styles."))
            }
        default:
            if let item = model.selectedItem {
                FontDetailView(item: item).id(item.id)
            } else {
                ContentUnavailableView("Select a Font", systemImage: "textformat",
                                       description: Text("Previews load on demand — nothing is installed until you click Install."))
            }
        }
    }
}

/// Shared preview-text + size controls shown above every list.
struct PreviewBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            Image(systemName: "character.cursor.ibeam")
                .foregroundStyle(.secondary)
            TextField("Type to preview…", text: $model.previewText)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
            if !model.previewText.isEmpty {
                Button { model.previewText = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.tertiary)
                    .help("Use font names")
            }
            Divider().frame(height: 16)
            Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
            Slider(value: $model.previewSize, in: 12...120)
                .frame(width: 110)
                .controlSize(.small)
            Text("\(Int(model.previewSize)) pt")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

struct SourceBadge: View {
    let source: FontSource

    var body: some View {
        Text(source.label)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch source {
        case .google: .blue
        case .dafont: .orange
        case .fontshare: .purple
        case .other: .gray
        }
    }
}

struct LicenseBadge: View {
    let license: String

    var body: some View {
        Text(license)
            .font(.caption2.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        let l = license.lowercased()
        if l.contains("100%") || l.contains("public domain") || l.contains("ofl") || l.contains("open source")
            || l.contains("open font license") || l.contains("free font license") { return .green }
        if l.contains("personal") || l.contains("demo") || l.contains("shareware") { return .orange }
        return .secondary
    }
}

struct LoadingFooter: View {
    let state: LoadState
    let retry: () -> Void

    var body: some View {
        HStack {
            Spacer()
            switch state {
            case .loading: ProgressView().controlSize(.small)
            case let .failed(msg):
                Text(msg).font(.caption).foregroundStyle(.secondary)
                Button("Retry", action: retry)
            default: EmptyView()
            }
            Spacer()
        }
        .padding(.vertical, 8)
    }
}
