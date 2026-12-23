import AppKit
import SwiftUI
import TidyCore

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case dashboard, smartScan, performance, monitor, largeFiles, diskMap, appData, downloads, devTools, admin, storageAudit, duplicates, apps, guide, history, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "Overview"
        case .smartScan: "Scan & Clean".tr
        case .performance: "Speed".tr
        case .monitor: "Trends".tr
        case .largeFiles: "Big Files".tr
        case .diskMap: "Storage Map".tr
        case .appData: "Apps' Hidden Data".tr
        case .downloads: "Downloads".tr
        case .devTools: "Developer Extras".tr
        case .admin: "System Files".tr
        case .storageAudit: "Storage Report".tr
        case .duplicates: "Duplicate Files".tr
        case .apps: "Uninstall Apps".tr
        case .guide: "Help".tr
        case .history: "History".tr
        case .settings: "Settings".tr
        }
    }

    var symbol: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.67percent"
        case .smartScan: "sparkles"
        case .performance: "speedometer"
        case .monitor: "chart.line.uptrend.xyaxis"
        case .largeFiles: "doc.text.magnifyingglass"
        case .diskMap: "square.grid.3x3.square"
        case .appData: "externaldrive.badge.person.crop"
        case .downloads: "arrow.down.circle"
        case .devTools: "wrench.and.screwdriver"
        case .admin: "lock.shield"
        case .storageAudit: "list.bullet.rectangle.portrait"
        case .duplicates: "plus.square.on.square"
        case .apps: "app.badge"
        case .guide: "book"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }

    /// Permissions this page needs to see everything. Checked every time the
    /// page opens, and again when the user returns from System Settings.
    var requiredPermissions: [TidyPermission] {
        switch self {
        case .smartScan, .storageAudit, .apps: [.fullDiskAccess]
        case .downloads: [.fullDiskAccess, .downloads]
        case .appData: [.fullDiskAccess]
        case .largeFiles, .duplicates, .diskMap: [.fullDiskAccess, .desktop, .documents, .downloads]
        case .dashboard: [.fullDiskAccess]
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

/// Usage of the disk by broad category, for the Dashboard.
struct UsageSlice: Identifiable, Hashable {
    let id: String
    let name: String
    let symbol: String
    let bytes: Int64
    let color: Color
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
        case .diskMap where diskMap.path.count > 1: true
        default: !backStack.isEmpty
        }
    }

    func goBack() {
        if selection == .smartScan && phase == .done { backToResults() }
        else if selection == .smartScan && phase == .results && openCategory != nil { openCategory = nil }
        else if selection == .diskMap && diskMap.path.count > 1 { diskMap.go(to: diskMap.path.count - 2) }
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
    var usage: [UsageSlice] = []
    var usageLoading = false
    var hasFullDiskAccess = FullDiskAccess.isGranted()
    var showOnboarding = false
    static let welcomeDoneKey = "welcomeDone"

    // Smart Scan
    var phase: ScanPhase = .idle
    /// Regular or Advanced. Rescans (after quitting an app) keep the mode.
    var scanMode: ScanMode = .regular
    /// Large folders a Deep Scan does not remove, so no space is unexplained.
    var bigPlaces: [BigPlace] = []
    var measuringBigPlaces = false

    func loadBigPlaces() {
        guard !measuringBigPlaces else { return }
        measuringBigPlaces = true
        let env = self.env
        Task { [weak self] in
            let found = await Task.detached(priority: .utility) { BigPlaces.measure(env: env) }.value
            self?.bigPlaces = found
            self?.measuringBigPlaces = false
        }
    }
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

    let largeFiles: LargeFilesModel
    let duplicates: DuplicatesModel
    let apps: AppsModel
    let guide: GuideModel
    let diskMap: DiskMapModel
    let audit: AuditModel
    let appData: AppDataModel
    let downloads: DownloadsModel
    let devTools: DevToolsModel
    let admin: AdminModel
    let performance: PerformanceModel
    let monitor: MonitorModel
    let license: LicenseModel

    init() {
        let env = TidyEnvironment.live
        settingsStore = SettingsStore(env: env)
        history = HistoryStore(env: env)
        freeSpaceHistory = FreeSpaceHistory(env: env)
        settings = SettingsStore(env: env).load()
        largeFiles = LargeFilesModel(env: env)
        duplicates = DuplicatesModel(env: env)
        apps = AppsModel(env: env)
        guide = GuideModel(env: env)
        diskMap = DiskMapModel(env: env)
        audit = AuditModel(env: env)
        appData = AppDataModel(env: env)
        downloads = DownloadsModel(env: env)
        devTools = DevToolsModel(env: env)
        admin = AdminModel(env: env)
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

    func loadUsage() async {
        guard !usageLoading, usage.isEmpty else { return }
        usageLoading = true
        defer { usageLoading = false }
        let home = env.home
        let groups: [(String, String, String, [URL], Color)] = [
            ("apps", "Apps", "app", [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")], .blue),
            ("docs", "Documents", "doc", ["Documents", "Desktop"].map { home.appendingPathComponent($0) }, .indigo),
            ("downloads", "Downloads", "arrow.down.circle", [home.appendingPathComponent("Downloads")], .teal),
            ("media", "Photos, Music & Movies", "photo", ["Pictures", "Music", "Movies"].map { home.appendingPathComponent($0) }, .pink),
            ("dev", "Developer", "hammer", ["Library/Developer", "Library/Android", ".gradle", ".npm", ".android", ".ollama"]
                .map { home.appendingPathComponent($0) }, .orange),
            ("library", "App data (~/Library)", "folder", [home.appendingPathComponent("Library")], .purple)
        ]
        // Everything else in the home folder (project folders, backups, other
        // hidden folders), so it is not wrongly counted as macOS.
        let counted: Set<String> = ["Applications", "Documents", "Desktop", "Downloads", "Pictures", "Music",
                                    "Movies", "Library", ".gradle", ".npm", ".android", ".ollama", ".Trash"]
        let others = ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [])
            .filter { !counted.contains($0) }
            .map { home.appendingPathComponent($0) }
        let allGroups = groups + [("projects", "Projects & other folders", "folder.badge.gearshape", others, Color.green),
                                  ("trash", "Trash", "trash", [home.appendingPathComponent(".Trash")], Color.brown)]
        var slices: [UsageSlice] = []
        await withTaskGroup(of: UsageSlice.self) { group in
            for (id, name, symbol, urls, color) in allGroups {
                group.addTask {
                    let ledger = FileSizer.Ledger()
                    var total: Int64 = 0
                    for url in urls where FileManager.default.fileExists(atPath: url.path) {
                        total += FileSizer.measure(url, ledger: ledger).bytes
                    }
                    return UsageSlice(id: id, name: name.tr, symbol: symbol, bytes: total, color: color)
                }
            }
            for await slice in group { slices.append(slice) }
        }
        // ~/Library includes Developer; avoid counting it twice.
        if let dev = slices.first(where: { $0.id == "dev" }), let libIndex = slices.firstIndex(where: { $0.id == "library" }) {
            let devInLibrary = ["Library/Developer", "Library/Android"].reduce(Int64(0)) { sum, rel in
                sum + FileSizer.measure(home.appendingPathComponent(rel)).bytes
            }
            let lib = slices[libIndex]
            slices[libIndex] = UsageSlice(id: lib.id, name: lib.name, symbol: lib.symbol,
                                          bytes: max(0, lib.bytes - min(devInLibrary, dev.bytes)), color: lib.color)
        }
        if let disk {
            let known = slices.reduce(Int64(0)) { $0 + $1.bytes }
            slices.append(UsageSlice(id: "system", name: "macOS & system files".tr, symbol: "gearshape.2",
                                     bytes: max(0, disk.used - known), color: .gray))
        }
        usage = slices.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    // MARK: Smart Scan

    var isScanning: Bool { phase == .scanning }

    func startScan(_ mode: ScanMode? = nil) {
        if let mode { scanMode = mode }
        let mode = scanMode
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
                    try await engine.scan(settings: settings, mode: mode) { event in
                        Task { @MainActor [weak self] in self?.handle(event) }
                    }
                }.value
                guard let self else { return }
                self.report = result
                self.liveItems = result.items
                // Regular: Safe items are pre-ticked (still removed only when you press Remove).
                // Advanced: nothing is ticked; you pick one by one.
                self.selectedIDs = mode == .advanced ? [] : Set(result.items.filter { $0.tier == .safe && $0.isCleanable }.map(\.id))
                self.phase = .results
                if mode == .advanced { self.loadBigPlaces() } else { self.bigPlaces = [] }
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
        case .folderRequest:
            break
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

    // MARK: Folder requests

    /// Lets the user point a rule at an app's cache folder.
    func chooseFolder(for request: FolderRequest) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Cache Folder"
        panel.message = String(localized: "Choose the cache folder for \(request.appName). \(request.hint)")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let problem = Self.problemWithCacheFolder(url, env: env) {
            errorMessage = problem
            return
        }
        settings.customCacheFolders[request.ruleID] = url.path
    }

    static func problemWithCacheFolder(_ url: URL, env: TidyEnvironment) -> String? {
        let path = url.standardizedFileURL
        if path.path == env.home.path || env.personalFolders.contains(where: { $0.path == path.path }) {
            return "Choose the cache folder itself, not a whole personal folder.".tr
        }
        let names = path.pathComponents.map { $0.lowercased() }
        if names.contains("projects") || names.contains(".git") {
            return "That folder holds projects. Choose the Cache folder instead.".tr
        }
        if !path.path.hasPrefix(env.home.path + "/") {
            return "Choose a folder inside your home folder.".tr
        }
        return nil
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

/// "Stop these helpers?" — confirmed by the user before anything stops.
struct StopRequest: Identifiable {
    let id = UUID()
    let processes: [BackgroundProcess]
}
