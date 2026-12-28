import AppKit
import ServiceManagement
import SwiftUI
import TidyCore

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, smartScan, space, apps, performance, monitor, history, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Overview"
        case .smartScan: "Scan & Clean".tr
        case .space: "Where Space Went".tr
        case .apps: "Uninstall Apps".tr
        case .performance: "Speed".tr
        case .monitor: "Trends".tr
        case .history: "History".tr
        case .settings: "Settings".tr
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.67percent"
        case .smartScan: "sparkles"
        case .space: "chart.pie"
        case .apps: "shippingbox"
        case .performance: "speedometer"
        case .monitor: "chart.line.uptrend.xyaxis"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }

    /// Permissions this page needs to see everything. Checked every time the
    /// page opens, and again when the user returns from System Settings.
    var requiredPermissions: [TidyPermission] {
        switch self {
        case .dashboard, .smartScan: [.fullDiskAccess]
        default: []
        }
    }

    /// Cmd-1 ... Cmd-9, and Cmd-, for Settings.
    var shortcut: KeyEquivalent {
        if self == .settings { return KeyEquivalent(",") }
        let index = (SidebarSection.allCases.firstIndex(of: self) ?? 0) + 1
        return KeyEquivalent(Character(String(min(index, 9))))
    }
}

enum ScanPhase: Equatable {
    case idle, scanning, results, cleaning, done
}

/// How the items of a category are ordered in Smart Scan.
enum ScanSort: String, CaseIterable, Identifiable {
    case size, name, age
    var id: String { rawValue }
    var title: String {
        switch self { case .size: "Size".tr; case .name: "Name".tr; case .age: "Oldest first".tr }
    }
}

@Observable
@MainActor
final class AppModel {
    let env = TidyEnvironment.live
    let settingsStore: SettingsStore
    let history: HistoryStore
    let freeSpaceHistory: FreeSpaceHistory

    var settings: TidySettings {
        didSet { if settings != oldValue { settingsStore.save(settings) } }
    }

    var selection: SidebarSection = .dashboard {
        didSet { if selection != oldValue && !goingBack { backStack.append(oldValue); if backStack.count > 30 { backStack.removeFirst() } } }
    }
    private(set) var backStack: [SidebarSection] = []
    private var goingBack = false

    /// Back goes one step up inside the page first, then to the page before.
    var canGoBack: Bool {
        switch selection {
        case .smartScan where phase == .done || (phase == .results && openCategory != nil): true
        default: !backStack.isEmpty
        }
    }

    func goBack() {
        if selection == .smartScan && phase == .done { backToResults() }
        else if selection == .smartScan && phase == .results && openCategory != nil { openCategory = nil }
        else if let previous = backStack.popLast() {
            goingBack = true
            selection = previous
            goingBack = false
        }
    }

    /// Returns from the "done" screen to the list, without scanning again.
    /// Removed things leave the list; a practice run leaves it as it was.
    func backToResults() {
        guard phase == .done, var current = report else { resetScan(); return }
        if let result = lastResult, !result.dryRun {
            let gone = Set(result.entry.items.map { $0.originalPath.lowercased() })
            current.items.removeAll {
                gone.contains($0.url.path.lowercased()) || !FileManager.default.fileExists(atPath: $0.url.path)
            }
        }
        report = current
        liveItems = current.items
        selectedIDs.formIntersection(current.items.map(\.id))
        lastResult = nil
        phase = .results
    }
    var disk: DiskInfo?
    var freeSpaceSamples: [FreeSpaceSample] = []
    var hasFullDiskAccess = FullDiskAccess.isGranted()
    var showOnboarding = false
    static let welcomeDoneKey = "welcomeDone"

    // Smart Scan
    var phase: ScanPhase = .idle
    /// Regular or Advanced. Rescans (after quitting an app) keep the mode.
    var currentRule = ""
    var currentPath = ""
    var liveItems: [JunkItem] = []
    var report: ScanReport?
    var selectedIDs: Set<UUID> = []
    var openCategory: CategoryID?
    var cleanProgress: Double = 0
    var cleanCurrent = ""
    var lastResult: CleanResult?
    var scanSearch = ""
    var scanSort: ScanSort = .size
    /// App the user asked to quit (shown in a confirmation first).
    var quitRequest: QuitRequest?
    /// Background helpers the user may stop (shown in a confirmation first).
    var stopRequest: StopRequest?
    private var scanTask: Task<Void, Never>?
    private var lastPathUpdate = Date.distantPast

    var historyEntries: [HistoryEntry] = []
    var errorMessage: String?

    var launchAtLogin = SMAppService.mainApp.status == .enabled

    /// Registers Tidy as a login item. macOS shows its own notice.
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Tidy: login item change failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Puts back everything one clean moved to the Trash.
    func putBack(_ entry: HistoryEntry) {
        let items = entry.items.filter { $0.trashPath != nil && !$0.restored }
        Task { [weak self] in
            var failed = 0
            for item in items {
                do { try await self?.history.restore(entryID: entry.id, itemID: item.id) } catch { failed += 1 }
            }
            guard let self else { return }
            await self.loadHistory()
            await self.refreshDisk()
            self.errorMessage = failed == 0
                ? String(localized: "Put back \(items.count) item\(plural(items.count)) from the Trash.")
                : String(localized: "Put back \(items.count - failed). \(failed) could not be restored; look in the Trash.")
        }
    }

    // MARK: Single items

    /// Caches the user pressed the trash button on, waiting for a yes.
    var trashRequest: TrashRequest?
    /// Goes up after every removal, so open lists measure again.
    var removalCount = 0

    func moveToTrash(_ items: [JunkItem]) {
        trashRequest = nil
        let cleaner = Cleaner(env: env, history: history)
        let settings = self.settings
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                await cleaner.clean(items, origin: .smartScan, settings: settings, toTrash: true)
            }.value
            guard let self else { return }
            if result.dryRun {
                self.errorMessage = "Practice mode is on, so nothing was moved.".tr
            } else {
                let gone = Set(result.entry.items.map { $0.originalPath.lowercased() })
                let isGone = { (item: JunkItem) in
                    gone.contains(item.url.path.lowercased()) || !FileManager.default.fileExists(atPath: item.url.path)
                }
                self.selectedIDs.subtract(items.filter(isGone).map(\.id))
                self.report?.items.removeAll(where: isGone)
                self.liveItems.removeAll(where: isGone)
                if let first = result.skipped.first { self.errorMessage = first.reason }
            }
            self.removalCount += 1
            await self.loadHistory()
            await self.refreshDisk()
        }
    }

    func uninstall(_ app: RemovableApp) {
        let tool = Uninstaller(env: env, history: history)
        let settings = self.settings
        Task { [weak self] in
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try await tool.uninstall(app, settings: settings)
                }.value
                if settings.dryRun { self?.errorMessage = "Practice mode is on, so nothing was moved.".tr }
            } catch {
                self?.errorMessage = (error as? UninstallError)?.message ?? error.localizedDescription
            }
            self?.removalCount += 1
            await self?.loadHistory()
            await self?.refreshDisk()
        }
    }

    let performance: PerformanceModel
    let monitor: MonitorModel
    let license: LicenseModel

    init() {
        let env = TidyEnvironment.live
        settingsStore = SettingsStore(env: env)
        history = HistoryStore(env: env)
        freeSpaceHistory = FreeSpaceHistory(env: env)
        settings = SettingsStore(env: env).load()
        performance = PerformanceModel(env: env)
        monitor = MonitorModel(env: env)
        license = LicenseModel(env: env)
        showOnboarding = !UserDefaults.standard.bool(forKey: Self.welcomeDoneKey)
            || (!hasFullDiskAccess && !UserDefaults.standard.bool(forKey: "onboardingDismissed"))
    }

    // MARK: Disk

    func refreshDisk() async {
        guard let info = DiskInfo.read(volume: env.volume) else { return }
        disk = info
        await freeSpaceHistory.record(info)
        freeSpaceSamples = await freeSpaceHistory.last(days: 30)
    }

    func refreshFullDiskAccess() {
        hasFullDiskAccess = FullDiskAccess.isGranted()
        // The first-run guide has one more page, so it closes itself.
        if hasFullDiskAccess && UserDefaults.standard.bool(forKey: Self.welcomeDoneKey) { showOnboarding = false }
        refreshPermissions()
    }

    /// Permissions the selected page needs and does not have yet.
    var missingPermissions: [TidyPermission] = []

    func refreshPermissions() {
        missingPermissions = PermissionCenter.missing(selection.requiredPermissions)
    }

    // MARK: Smart Scan

    var isScanning: Bool { phase == .scanning }

    func startScan() {
        guard phase != .scanning && phase != .cleaning else { return }
        scanTask?.cancel()
        phase = .scanning
        liveItems = []
        report = nil
        selectedIDs = []
        openCategory = nil
        lastResult = nil
        currentPath = ""
        let engine = ScanEngine(env: env)
        let settings = self.settings
        scanTask = Task { [weak self] in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try await engine.scan(settings: settings) { event in
                        Task { @MainActor [weak self] in self?.handle(event) }
                    }
                }.value
                guard let self else { return }
                self.report = result
                self.liveItems = result.items
                // Safe items come ticked; they are removed only when you press Remove.
                self.selectedIDs = Set(result.items.filter { $0.tier == .safe && $0.isCleanable }.map(\.id))
                self.phase = .results
            } catch {
                guard let self else { return }
                self.phase = self.report == nil ? .idle : .results
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        phase = .idle
    }

    private func handle(_ event: ScanEvent) {
        guard phase == .scanning else { return }
        switch event {
        case .ruleStarted(let title, _):
            currentRule = title
        case .currentPath(let path):
            // Throttle the ticker so the UI stays smooth.
            if Date().timeIntervalSince(lastPathUpdate) > 0.08 {
                currentPath = path
                lastPathUpdate = Date()
            }
        case .found(let item):
            liveItems.append(item)
        }
    }

    func items(in category: CategoryID) -> [JunkItem] {
        (report?.items ?? liveItems).filter { $0.category == category }
    }

    /// The items of a category after the search box and the sort order.
    func visibleItems(in category: CategoryID) -> [JunkItem] {
        var list = items(in: category)
        let query = scanSearch.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.subtitle.localizedCaseInsensitiveContains(query)
                    || $0.url.path.localizedCaseInsensitiveContains(query)
            }
        }
        switch scanSort {
        case .size: list.sort { $0.allocatedSize > $1.allocatedSize }
        case .name: list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .age: list.sort { ($0.newestModification ?? .distantFuture) < ($1.newestModification ?? .distantFuture) }
        }
        return list
    }

    // MARK: Apps that block items

    /// Running apps that match a rule's owner pattern. Only regular apps
    /// (with a Dock icon) are offered; background tools are never quit.
    func runningApps(for owner: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular &&
                app.bundleIdentifier != Bundle.main.bundleIdentifier &&
                OwnerMatch.matches(owner, bundleID: app.bundleIdentifier, name: app.localizedName,
                                   executable: app.executableURL?.lastPathComponent)
        }
    }

    /// Ask the user before quitting: sets `quitRequest`, which shows a dialog.
    func askToQuit(owner: String) {
        let apps = runningApps(for: owner)
        guard !apps.isEmpty else {
            if let kind = BackgroundKind(owner: owner) {
                let found = BackgroundProcesses.find(kind)
                if !found.isEmpty { stopRequest = StopRequest(processes: found); return }
            }
            errorMessage = String(localized: "\(owner) is running in the background, and Tidy did not find a helper it can safely stop. Close it yourself (for a website server, press Ctrl+C in its Terminal window), then scan again.")
            return
        }
        let names = Array(Set(apps.compactMap(\.localizedName))).sorted()
        let bytes = (report?.items ?? []).filter { $0.blockedOwner == owner }.reduce(Int64(0)) { $0 + $1.allocatedSize }
        quitRequest = QuitRequest(owner: owner, names: names, bytes: bytes)
    }

    /// Runs only after the user confirmed the dialog. Asks the apps to quit
    /// normally (they may ask to save documents), then scans again.
    func confirmQuit(_ request: QuitRequest) {
        quitRequest = nil
        let apps = runningApps(for: request.owner)
        for app in apps { app.terminate() }
        Task { [weak self] in
            for _ in 0..<20 where apps.contains(where: { !$0.isTerminated }) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard let self else { return }
            if apps.contains(where: { !$0.isTerminated }) {
                self.errorMessage = String(localized: "\(request.names.joined(separator: ", ")) did not quit yet. It may be waiting for you to save something.")
            }
            self.phase = .idle
            self.startScan()
        }
    }

    /// Runs only after the user confirmed the list, then scans again.
    func confirmStop(_ request: StopRequest) {
        stopRequest = nil
        let stopped = BackgroundProcesses.stop(request.processes)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            if stopped < request.processes.count {
                self.errorMessage = "Some helpers could not be stopped.".tr
            }
            self.phase = .idle
            self.startScan()
        }
    }

    /// Puts back what the last clean moved to the Trash.
    var undoableItems: [HistoryItem] {
        guard let result = lastResult, !result.dryRun else { return [] }
        return result.entry.items.filter { $0.trashPath != nil }
    }

    func undoLastClean() {
        guard let entry = lastResult?.entry else { return }
        let items = undoableItems
        Task { [weak self] in
            var failed = 0
            for item in items {
                do { try await self?.history.restore(entryID: entry.id, itemID: item.id) } catch { failed += 1 }
            }
            guard let self else { return }
            await self.loadHistory()
            await self.refreshDisk()
            self.errorMessage = failed == 0
                ? String(localized: "Put back \(items.count) item\(plural(items.count)) from the Trash.")
                : String(localized: "Put back \(items.count - failed). \(failed) could not be restored; look in the Trash.")
            self.lastResult = nil
            self.phase = .idle
            self.startScan()
        }
    }

    /// Categories ordered by size: cards reorder when the scan finishes.
    var categoriesBySize: [CategoryID] {
        let source = report?.items ?? liveItems
        let present = Set(source.map(\.category))
        return CategoryID.allCases.filter { present.contains($0) }.sorted { a, b in
            let sa = source.filter { $0.category == a }.reduce(Int64(0)) { $0 + $1.allocatedSize }
            let sb = source.filter { $0.category == b }.reduce(Int64(0)) { $0 + $1.allocatedSize }
            return phase == .scanning ? a.rawValue < b.rawValue : sa > sb
        }
    }

    var selectedItems: [JunkItem] {
        (report?.items ?? []).filter { selectedIDs.contains($0.id) && $0.isCleanable }
    }

    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.allocatedSize } }

    func toggle(_ item: JunkItem) {
        guard item.isCleanable else { return }
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
    }

    func setAll(in category: CategoryID, tier: Tier, selected: Bool) {
        for item in items(in: category) where item.tier == tier && item.isCleanable {
            if selected { selectedIDs.insert(item.id) } else { selectedIDs.remove(item.id) }
        }
    }

    func clean() {
        let items = selectedItems
        guard !items.isEmpty, phase == .results else { return }
        phase = .cleaning
        cleanProgress = 0
        let cleaner = Cleaner(env: env, history: history)
        let settings = self.settings
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                await cleaner.clean(items, origin: .smartScan, settings: settings) { done, total, title in
                    Task { @MainActor [weak self] in
                        self?.cleanProgress = total > 0 ? Double(done) / Double(total) : 1
                        self?.cleanCurrent = title
                    }
                }
            }.value
            guard let self else { return }
            self.lastResult = result
            self.cleanProgress = 1
            self.phase = .done
            if self.settings.soundEnabled { NSSound(named: "Glass")?.play() }
            await self.refreshDisk()
            await self.loadHistory()
        }
    }

    func resetScan() {
        phase = .idle
        report = nil
        liveItems = []
        selectedIDs = []
        lastResult = nil
    }

    // MARK: History

    func loadHistory() async {
        historyEntries = await history.entries().sorted { $0.date > $1.date }
    }

    func restore(entry: HistoryEntry, item: HistoryItem) async {
        do {
            try await history.restore(entryID: entry.id, itemID: item.id)
        } catch {
            errorMessage = (error as? RestoreError)?.description ?? error.localizedDescription
        }
        await loadHistory()
        await refreshDisk()
    }
}

/// "Quit Chrome and scan again?" — confirmed by the user before anything quits.
struct QuitRequest: Identifiable, Equatable {
    var id: String { owner }
    let owner: String
    let names: [String]
    let bytes: Int64
}

struct TrashRequest: Identifiable {
    let id = UUID()
    let items: [JunkItem]
    var bytes: Int64 { items.reduce(0) { $0 + $1.allocatedSize } }
    /// Every folder that will move, so the warning hides nothing.
    var paths: String {
        items.prefix(10).map(\.url.path).joined(separator: "\n") + (items.count > 10 ? "\n… +\(items.count - 10)" : "")
    }
}

/// "Stop these helpers?" — confirmed by the user before anything stops.
struct StopRequest: Identifiable {
    let id = UUID()
    let processes: [BackgroundProcess]
}
