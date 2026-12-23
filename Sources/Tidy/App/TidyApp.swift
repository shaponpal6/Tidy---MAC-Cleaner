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
        AppLanguage.apply(model.settings.guideLanguage)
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
                    model.monitor.start(model: model)
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandMenu("Scan") {
                Button("Start Quick Scan") {
                    model.selection = .smartScan
                    if !model.isScanning { model.startScan(.regular) }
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
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                if model.settings.menuBarLiveStats, let live = model.monitor.live {
                    Text(Self.liveText(live)).monospacedDigit()
                }
            }
            .accessibilityLabel("Tidy")
        }
        .menuBarExtraStyle(.window)
    }
}

extension TidyApp {
    /// "M 72% C 31%": memory in use and CPU busy.
    static func liveText(_ s: SystemSnapshot) -> String {
        var parts: [String] = []
        if let m = s.memory, m.total > 0 { parts.append("M \(Int(Double(m.used) / Double(m.total) * 100))%") }
        if let c = s.cpu { parts.append("C \(Int(c.busy * 100))%") }
        return parts.joined(separator: " ")
    }
}

/// Keeps Tidy running in the menu bar after the window closes, so the
/// reminders keep working.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
