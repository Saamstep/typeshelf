import AppKit
import SwiftUI

enum ProjectArrangement: String, CaseIterable, Identifiable {
    case byPurpose, orderAdded

    var id: String { rawValue }
    var label: String {
        switch self {
        case .byPurpose: "By Purpose"
        case .orderAdded: "Order Added"
        }
    }
}

/// A project's mood board: its name, notes and a card per entry.
struct ProjectBoardView: View {
    let projectID: UUID
    @Environment(AppModel.self) private var model
    @AppStorage("projectArrangement") private var arrangement: ProjectArrangement = .byPurpose

    private let columns = [GridItem(.adaptive(minimum: 240), spacing: 12, alignment: .top)]

    var body: some View {
        if let project = model.projects.project(projectID) {
            board(project)
        }
    }

    private func board(_ project: FontProject) -> some View {
        Group {
            if project.entries.isEmpty {
                ContentUnavailableView {
                    Label("No Fonts Yet", systemImage: "square.grid.2x2")
                } description: {
                    Text("Right-click a font in Google Fonts, Dafont, Fontshare or Installed and choose Add to Project, "
                        + "or use the Add to Project button next to Install.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    // One grid per purpose rather than grid sections: a card that changes purpose has to
                    // be rebuilt, and a single lazy grid keeps showing its old contents.
                    VStack(alignment: .leading, spacing: 18) {
                        switch arrangement {
                        case .byPurpose:
                            ForEach(project.groupedByPurpose()) { group in
                                VStack(alignment: .leading, spacing: 8) {
                                    SectionTitle(group.purpose.isEmpty ? "No Purpose" : group.purpose)
                                    grid(group.entries, in: project)
                                }
                            }
                        case .orderAdded:
                            grid(project.entries, in: project)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                PreviewBar()
                ProjectHeader(project: project)
                Divider()
            }
            .background(.bar)
        }
        .toolbar {
            ToolbarItem {
                Picker("Arrange", selection: $arrangement) {
                    ForEach(ProjectArrangement.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .help("Arrange")
            }
        }
        .navigationTitle(project.name)
        .navigationSubtitle("\(project.fontCount) font\(project.fontCount == 1 ? "" : "s")")
    }

    private func grid(_ entries: [ProjectEntry], in project: FontProject) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(entries) { entry in
                ProjectCard(project: project, entry: entry, withinPurpose: arrangement == .byPurpose)
            }
        }
    }
}

/// The editable name and notes above the board.
private struct ProjectHeader: View {
    let project: FontProject
    @Environment(AppModel.self) private var model
    /// The unsaved name while it's being edited.
    @State private var draft: String?
    @FocusState private var editingName: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Project name", text: .draft($draft, saved: project.name))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .semibold))
                .focused($editingName)
                .onSubmit(commitName)
            TextField("Notes: the look and feel you’re after…",
                      text: Binding(get: { model.projects.project(project.id)?.notes ?? "" },
                                    set: { model.projects.setNotes($0, for: project.id) }),
                      axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .onChange(of: editingName) { _, focused in if !focused { commitName() } }
        .commitsPendingEdits(commitName)
    }

    private func commitName() {
        guard let name = draft else { return }
        model.projects.rename(project.id, to: name)
        draft = nil
    }
}

struct ProjectCard: View {
    let project: FontProject
    let entry: ProjectEntry
    /// Move Earlier/Later stay inside the purpose group when the board is grouped.
    let withinPurpose: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let item = model.liveItem(for: entry.font)
        let selected = model.selectedID == entry.id.uuidString
        let shape = RoundedRectangle(cornerRadius: 10)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                PurposeField(project: project, entry: entry)
                menu(for: item)
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 10) {
                    FontPreview(item: item, text: model.text(for: item), size: model.previewSize)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        SourceBadge(source: item.source)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: select)
                InstallButton(item: item, compact: true)
            }
        }
        .padding(12)
        .background {
            // Tap targets are behind or beside the controls, so those keep their own clicks.
            shape.fill(.quaternary.opacity(0.5))
                .onTapGesture(perform: select)
        }
        .overlay {
            shape.strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor),
                               lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select() {
        // Ends editing in any text field, which saves it.
        NSApp.keyWindow?.makeFirstResponder(nil)
        model.selectedID = entry.id.uuidString
    }

    private func menu(for item: FontItem) -> some View {
        Menu {
            Button("Add Again for Another Purpose") { model.projects.add([item], to: project.id) }
            Divider()
            Button("Move Earlier") { move(by: -1) }
                .disabled(project.moveTarget(entryID: entry.id, by: -1, withinPurpose: withinPurpose) == nil)
            Button("Move Later") { move(by: 1) }
                .disabled(project.moveTarget(entryID: entry.id, by: 1, withinPurpose: withinPurpose) == nil)
            Divider()
            Button("Remove from Project", role: .destructive) {
                model.projects.remove(entryID: entry.id, from: project.id)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More actions")
    }

    private func move(by offset: Int) {
        model.projects.move(entryID: entry.id, by: offset, in: project.id, withinPurpose: withinPurpose)
    }
}

/// A text box for a card's purpose, with the project's other purposes as suggestions.
///
/// The text is saved when editing ends rather than per keystroke, because saving regroups the board
/// and would move the card out from under the cursor.
private struct PurposeField: View {
    let project: FontProject
    let entry: ProjectEntry
    @Environment(AppModel.self) private var model
    /// The unsaved text while it's being edited.
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        let suggestions = project.purposes.filter {
            FontProject.purposeKey($0) != FontProject.purposeKey(entry.purpose)
        }
        HStack(spacing: 4) {
            TextField("Purpose", text: .draft($draft, saved: entry.purpose))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(commit)
            if !suggestions.isEmpty {
                Menu {
                    ForEach(suggestions, id: \.self) { purpose in
                        Button(purpose) { use(purpose) }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Use a purpose from this project")
            }
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
        .commitsPendingEdits(commit)
    }

    private func use(_ suggestion: String) {
        // End any editing first, so the field can't write its older text over the suggestion.
        NSApp.keyWindow?.makeFirstResponder(nil)
        draft = nil
        model.projects.setPurpose(suggestion, entryID: entry.id, in: project.id)
    }

    private func commit() {
        guard let purpose = draft else { return }
        model.projects.setPurpose(purpose, entryID: entry.id, in: project.id)
        draft = nil
    }
}

private extension Binding where Value == String {
    /// Shows `saved` until the user changes it. A text field also writes its text back when editing ends,
    /// sometimes from a view that's already out of date; unchanged text must not become a pending edit.
    static func draft(_ draft: Binding<String?>, saved: String) -> Binding<String> {
        Binding(get: { draft.wrappedValue ?? saved },
                set: { if $0 != (draft.wrappedValue ?? saved) { draft.wrappedValue = $0 } })
    }
}

private extension View {
    /// Saves a field that is still being edited when its view goes away or the app is closing.
    func commitsPendingEdits(_ commit: @escaping () -> Void) -> some View {
        onDisappear(perform: commit)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                commit()
            }
    }
}

// MARK: Add to Project

/// The "Add to Project" menu used by context menus and the detail pane. The model is passed in
/// because menu content doesn't reliably inherit the environment.
struct AddToProjectMenu<MenuLabel: View>: View {
    let items: [FontItem]
    let model: AppModel
    @ViewBuilder let label: () -> MenuLabel

    var body: some View {
        Menu {
            ForEach(model.projects.all) { project in
                row(for: project)
            }
            if !model.projects.all.isEmpty { Divider() }
            Button("New Project…") { model.promptNewProject(adding: items) }
        } label: {
            label()
        }
    }

    @ViewBuilder
    private func row(for project: FontProject) -> some View {
        let missing = items.filter { !project.contains(fontID: $0.id) }
        if missing.isEmpty {
            Menu {
                Button("Add Again for Another Purpose") { model.projects.add(items, to: project.id) }
                Button("Remove from Project", role: .destructive) {
                    for item in items { model.projects.removeAll(fontID: item.id, from: project.id) }
                }
            } label: {
                Label(project.name, systemImage: "checkmark")
            }
        } else {
            // With a mixed selection, only the fonts that aren't on the board yet are added.
            Button(project.name) { model.projects.add(missing, to: project.id) }
        }
    }
}

extension AddToProjectMenu where MenuLabel == Text {
    init(items: [FontItem], model: AppModel) {
        self.init(items: items, model: model) { Text("Add to Project") }
    }
}
