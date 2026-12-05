import AppKit
import SwiftUI

/// Attaches the backup sheets and alerts to the main window.
struct BackupPresenter: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var backup = model.backup
        content
            .sheet(isPresented: Binding(get: { backup.exportSummary != nil },
                                        set: { if !$0, !backup.exporting { backup.exportSummary = nil } })) {
                ExportBackupSheet()
            }
            .sheet(isPresented: Binding(get: { backup.importSession != nil },
                                        set: { if !$0 { backup.closeImport() } })) {
                ImportBackupSheet()
                    .interactiveDismissDisabled(backup.importSession?.phase == .restoring)
            }
            .alert(backup.notice?.title ?? "", isPresented: Binding(get: { backup.notice != nil },
                                                                   set: { if !$0 { backup.notice = nil } }),
                   presenting: backup.notice) { notice in
                if let url = notice.revealURL {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
                Button("OK", role: .cancel) {}
            } message: { notice in
                Text(notice.message)
            }
            .overlay {
                if backup.loadingImport {
                    ProgressView("Reading backup…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
    }
}

extension View {
    func backupPresenter() -> some View { modifier(BackupPresenter()) }
}

// MARK: - Export

struct ExportBackupSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var backup = model.backup
        if let summary = backup.exportSummary {
            VStack(alignment: .leading, spacing: 16) {
                SheetHeader(symbol: "externaldrive.badge.plus", title: "Export Fonts Backup",
                            subtitle: "Save your installed fonts to a file you can import on another Mac.")

                if summary.isEmpty {
                    Text("There are no fonts in ~/Library/Fonts to back up.")
                        .foregroundStyle(.secondary)
                } else {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(summary.counts, id: \.source) { row in
                                HStack {
                                    BackupSourceBadge(source: row.source)
                                    Spacer()
                                    Text("\(row.families) famil\(row.families == 1 ? "y" : "ies")")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                        .padding(4)
                    }

                    Picker("Contents", selection: $backup.exportIncludesFiles) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Include font files")
                            Text("Complete. Restores everything, even offline. \(ByteCountFormatter.string(fromByteCount: Int64(summary.withFiles.payloadBytes), countStyle: .file)) before compression.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .tag(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("List only")
                            Text("Small. Fonts from Google Fonts, Dafont and Fontshare are downloaded again when you import.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .tag(false)
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()

                    if backup.exportIncludesFiles, summary.dafontFamilies > 0 {
                        Callout(symbol: "exclamationmark.triangle.fill", tint: .orange,
                                text: "Many Dafont fonts are free for personal use only. Keep this backup for yourself and don’t share it.")
                    }
                    if !backup.exportIncludesFiles, summary.otherFamilies > 0 {
                        Callout(symbol: "info.circle.fill", tint: .blue,
                                text: "\(summary.otherFamilies) famil\(summary.otherFamilies == 1 ? "y wasn’t" : "ies weren’t") installed by Typeshelf. A list-only backup names them but can’t restore them.")
                    }
                }

                HStack {
                    if backup.exporting {
                        ProgressView().controlSize(.small)
                        Text("Exporting…").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Cancel", role: .cancel) { backup.exportSummary = nil }
                        .keyboardShortcut(.cancelAction)
                        .disabled(backup.exporting)
                    Button("Export…") { Task { await backup.export() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(summary.isEmpty || backup.exporting)
                }
            }
            .padding(20)
            .frame(width: 440)
        }
    }
}

// MARK: - Import

struct ImportBackupSheet: View {
    @Environment(AppModel.self) private var model
    @AppStorage("preferStatic") private var preferStatic = false

    var body: some View {
        let backup = model.backup
        if let session = backup.importSession {
            VStack(alignment: .leading, spacing: 14) {
                SheetHeader(symbol: "externaldrive.badge.checkmark", title: title(session),
                            subtitle: subtitle(session))
                    .padding([.horizontal, .top], 20)

                switch session.phase {
                case .review: ReviewList(session: session)
                case .restoring, .finished: ProgressList(session: session)
                }

                footer(session)
                    .padding([.horizontal, .bottom], 20)
            }
            .frame(width: 520, height: 520)
        }
    }

    private func title(_ session: BackupModel.ImportSession) -> String {
        switch session.phase {
        case .review: "Import Fonts Backup"
        case .restoring: "Restoring Fonts…"
        case .finished: "Restore Complete"
        }
    }

    private func subtitle(_ session: BackupModel.ImportSession) -> String {
        let m = session.manifest
        let date = m.createdAt.formatted(date: .abbreviated, time: .shortened)
        let kind = m.includesFiles ? "includes font files" : "list only"
        return "\(session.fileName) · \(date) · \(kind)"
    }

    @ViewBuilder
    private func footer(_ session: BackupModel.ImportSession) -> some View {
        let backup = model.backup
        HStack {
            switch session.phase {
            case .review:
                Button("Select All") { backup.setAll(true) }
                Button("Select None") { backup.setAll(false) }
                Spacer()
                Button("Cancel", role: .cancel) { backup.closeImport() }
                    .keyboardShortcut(.cancelAction)
                Button(session.selectedCount == 1 ? "Restore 1 Family" : "Restore \(session.selectedCount) Families") {
                    Task { await backup.restore(library: model.library, preferStatic: preferStatic) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(session.selectedCount == 0)
            case .restoring:
                ProgressView(value: Double(session.completed), total: Double(max(session.total, 1)))
                    .frame(maxWidth: .infinity)
                Text("\(session.completed) of \(session.total)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button("Stop") { backup.cancelRestore() }
                    .disabled(session.cancelRequested)
            case .finished:
                let restored = session.outcomes.filter { if case .restored = $0.result { true } else { false } }.count
                let failed = session.outcomes.filter { if case .failed = $0.result { true } else { false } }.count
                Text(failed > 0 ? "\(restored) restored, \(failed) failed" : "\(restored) restored")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Show Installed") {
                    backup.closeImport()
                    model.section = .installed
                }
                Button("Done") { backup.closeImport() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct ReviewList: View {
    let session: BackupModel.ImportSession
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            ForEach(session.items) { item in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { model.backup.importSession?.items.first { $0.id == item.id }?.selected ?? false },
                        set: { new in
                            guard let i = model.backup.importSession?.items.firstIndex(where: { $0.id == item.id }) else { return }
                            model.backup.importSession?.items[i].selected = new
                        }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .disabled(!item.action.isRestorable)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.entry.family).fontWeight(.medium).lineLimit(1)
                            BackupSourceBadge(source: item.entry.source)
                        }
                        ActionLabel(action: item.action)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .opacity(item.action.isRestorable ? 1 : 0.7)
            }
        }
        .listStyle(.inset)
    }
}

private struct ProgressList: View {
    let session: BackupModel.ImportSession

    var body: some View {
        List {
            if let current = session.current {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Installing \(current)…")
                }
            }
            ForEach(session.outcomes) { outcome in
                HStack(spacing: 8) {
                    switch outcome.result {
                    case let .restored(files):
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(outcome.family)
                        Spacer()
                        Text("\(files) file\(files == 1 ? "" : "s")").foregroundStyle(.secondary).font(.caption)
                    case let .failed(reason):
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(outcome.family)
                            Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    case .skipped:
                        Image(systemName: "minus.circle").foregroundStyle(.secondary)
                        Text(outcome.family).foregroundStyle(.secondary)
                        Spacer()
                        Text("Skipped").foregroundStyle(.tertiary).font(.caption)
                    }
                }
            }
        }
        .listStyle(.inset)
    }
}

private struct ActionLabel: View {
    let action: Backup.Action

    var body: some View {
        Label {
            Text(text).lineLimit(2)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var text: String {
        switch action {
        case .alreadyInstalled: "Already installed"
        case let .installFiles(files): "Will install \(files.count) file\(files.count == 1 ? "" : "s") from the backup"
        case let .download(source): "Will download from \(source.label)"
        case let .unavailable(reason): reason
        }
    }

    private var symbol: String {
        switch action {
        case .alreadyInstalled: "checkmark.circle"
        case .installFiles: "arrow.down.doc.fill"
        case .download: "icloud.and.arrow.down.fill"
        case .unavailable: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch action {
        case .alreadyInstalled: .secondary
        case .installFiles: .green
        case .download: .blue
        case .unavailable: .orange
        }
    }
}

// MARK: - Shared pieces

private struct SheetHeader: View {
    let symbol: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 28))
                .foregroundStyle(.tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct Callout: View {
    let symbol: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// `SourceBadge` for a raw source id, so backups from newer versions still show something.
struct BackupSourceBadge: View {
    let source: String

    var body: some View {
        if let known = FontSource(rawValue: source) {
            SourceBadge(source: known)
        } else {
            Text(source.capitalized)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.gray.opacity(0.18), in: Capsule())
                .foregroundStyle(.gray)
        }
    }
}

/// File-menu items, shared by the menu bar, the Installed toolbar and Settings.
struct BackupMenuItems: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Export Fonts Backup…") {
            openWindow(id: "main")
            Task { await model.backup.beginExport(library: model.library) }
        }
        Button("Import Fonts Backup…") {
            openWindow(id: "main")
            Task { await model.backup.beginImport(library: model.library) }
        }
    }
}
