import AppKit
import SwiftUI

enum Appearance: String, CaseIterable, Identifiable {
    case dark, system, light
    var id: String { rawValue }
    var label: String { rawValue.capitalized }

    func apply() {
        NSApp.appearance = switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let stored = UserDefaults.standard.string(forKey: "appearance") ?? Appearance.dark.rawValue
        (Appearance(rawValue: stored) ?? .dark).apply()
    }

    // Installed fonts live in ~/Library/Fonts, so nothing needs this app to keep running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct TypeshelfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @AppStorage("appearance") private var appearance: Appearance = .dark

    var body: some Scene {
        Window("Typeshelf", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 600)
                .onChange(of: appearance, initial: true) { _, new in new.apply() }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Project…") { model.promptNewProject() }.keyboardShortcut("n")
            }
            CommandGroup(replacing: .importExport) {
                Button("Export Fonts Backup…") { Task { await model.backup.beginExport(library: model.library) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Import Fonts Backup…") { Task { await model.backup.beginImport(library: model.library) } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
            CommandMenu("Fonts") {
                Button("Browse Google Fonts") { model.section = .google }.keyboardShortcut("1")
                Button("Browse Dafont") { model.section = .dafont }.keyboardShortcut("2")
                Button("Browse Fontshare") { model.section = .fontshare }.keyboardShortcut("3")
                Button("Installed Fonts") { model.section = .installed }.keyboardShortcut("4")
                Divider()
                Button("Open Fonts Folder") { NSWorkspace.shared.open(Paths.fonts) }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}
