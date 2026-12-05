import AppKit
import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance: Appearance = .dark
    @AppStorage("preferStatic") private var preferStatic = false
    @State private var cacheSize = "…"

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, new in new.apply() }
            }

            Section {
                Toggle("Install static files instead of variable fonts", isOn: $preferStatic)
            } header: {
                Text("Google Fonts")
            } footer: {
                Text("Variable fonts are smaller and cover every weight, but some older apps only list static styles.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Installed fonts") {
                    HStack { BackupMenuItems() }
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Move your fonts to another Mac: export a backup here, then import it there.")
                    .foregroundStyle(.secondary)
            }

            Section("Storage") {
                LabeledContent("Fonts folder") {
                    Button("Open ~/Library/Fonts") { NSWorkspace.shared.open(Paths.fonts) }
                }
                LabeledContent("Preview cache") {
                    HStack {
                        Text(cacheSize).foregroundStyle(.secondary)
                        Button("Clear") { clearCache() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task { cacheSize = Self.formattedCacheSize() }
    }

    private func clearCache() {
        HTTP.session.configuration.urlCache?.removeAllCachedResponses()
        try? FileManager.default.removeItem(at: Paths.caches.appendingPathComponent("dafont"))
        try? FileManager.default.removeItem(at: Paths.caches.appendingPathComponent("fontshare"))
        cacheSize = Self.formattedCacheSize()
    }

    private static func formattedCacheSize() -> String {
        let fm = FileManager.default
        var total: Int64 = 0
        if let e = fm.enumerator(at: Paths.caches, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in e {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }
}
