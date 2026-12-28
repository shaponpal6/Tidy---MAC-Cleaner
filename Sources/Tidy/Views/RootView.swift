import Combine
import AppKit
import SwiftUI
import TidyCore

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section {
                    ForEach([SidebarSection.dashboard, .smartScan, .space, .apps, .performance, .monitor]) { row($0) }
                }
                Section("More") {
                    ForEach([SidebarSection.history, .settings]) { row($0) }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .safeAreaInset(edge: .bottom) { SidebarDiskFooter().padding(Tokens.Space.s) }
        } detail: {
            VStack(spacing: 0) {
                LicenseBanner()
                PermissionBanner()
                detail
            }
            .navigationTitle(model.selection.title)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left") { model.goBack() }
                        .disabled(!model.canGoBack)
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Go back")
                }
            }
            .task(id: model.selection) { model.refreshPermissions(); model.license.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.license.refresh() }
        }
        .sheet(isPresented: $model.showOnboarding) { OnboardingView() }
        .confirmationDialog("Move this cache to the Trash?",
                            isPresented: Binding(get: { model.trashRequest != nil },
                                                 set: { if !$0 { model.trashRequest = nil } }),
                            presenting: model.trashRequest) { request in
            Button("Move to Trash", role: .destructive) { model.moveToTrash(request.items) }
            Button("Cancel", role: .cancel) { model.trashRequest = nil }
        } message: { request in
            Text("\(request.items.first?.plainTitle ?? "") · \(ByteFormat.string(request.bytes))\n\(request.paths)\n\nWarning: the app may start slower or download things again. The space comes back when you empty the Trash.")
        }
        .alert("Tidy", isPresented: Binding(get: { model.errorMessage != nil },
                                            set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .task {
            await model.refreshDisk()
            await model.loadHistory()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshFullDiskAccess()
        }
    }

    private func row(_ section: SidebarSection) -> some View {
        Label {
            Text(section.title)
        } icon: {
            IconTile(symbol: section.symbol, color: section.color, size: 24)
        }
        .padding(.vertical, 2)
        .tag(section)
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .dashboard: DashboardView()
        case .smartScan: SmartScanView()
        case .space: SpaceView()
        case .apps: AppsView()
        case .performance: PerformanceView()
        case .monitor: MonitorView()
        case .history: HistoryView()
        case .settings: SettingsView()
        }
    }
}

/// Free space at the bottom of the sidebar.
private struct SidebarDiskFooter: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let disk = model.disk {
            VStack(alignment: .leading, spacing: Tokens.Space.xxs) {
                ProgressView(value: disk.usedFraction)
                    .tint(disk.usedFraction > 0.9 ? Tokens.Palette.danger : Tokens.Palette.accent)
                Text("\(ByteFormat.string(disk.available)) free of \(ByteFormat.string(disk.total))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    }
}
