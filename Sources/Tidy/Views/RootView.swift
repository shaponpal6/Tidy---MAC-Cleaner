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
                    ForEach([SidebarSection.dashboard, .smartScan, .performance, .monitor]) { row($0) }
                }
                Section("Free up space") {
                    ForEach([SidebarSection.diskMap, .appData, .downloads, .devTools, .admin, .largeFiles, .storageAudit, .duplicates, .apps]) { row($0) }
                }
                Section("More") {
                    ForEach([SidebarSection.guide, .history, .settings]) { row($0) }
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
        case .performance: PerformanceView()
        case .monitor: MonitorView()
        case .largeFiles: LargeFilesView()
        case .diskMap: DiskMapView()
        case .appData: AppDataView()
        case .downloads: DownloadsView()
        case .devTools: DevToolsView()
        case .admin: AdminView()
        case .storageAudit: StorageAuditView()
        case .duplicates: DuplicatesView()
        case .apps: AppsView()
        case .guide: GuideView()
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
