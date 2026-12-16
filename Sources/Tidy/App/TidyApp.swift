import AppKit
import SwiftUI
import TidyCore

@main
struct TidyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @State private var scheduler: Scheduler

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        _scheduler = State(initialValue: Scheduler(model: model))
    }

    var body: some Scene {
        Window("Tidy", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .task {
                    Notifier.requestPermission()
                    scheduler.start()
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandMenu("Scan") {
                Button("Start Smart Scan") {
                    model.selection = .smartScan
                    if !model.isScanning { model.startScan() }
                }
                .keyboardShortcut("r", modifiers: .command)
                Button("Cancel Scan") { model.cancelScan() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.isScanning)
            }
            CommandGroup(after: .sidebar) {
                ForEach(SidebarSection.allCases) { section in
                    Button(section.title) { model.selection = section }
                        .keyboardShortcut(section.shortcut, modifiers: .command)
                }
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(systemName: "sparkles")
                .accessibilityLabel("Tidy")
        }
        .menuBarExtraStyle(.window)
    }
}

/// Keeps Tidy running in the menu bar after the window closes, so the
/// schedule keeps working.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
