import AppKit
import SwiftUI
import TidyCore

// MARK: - App Data

@Observable
@MainActor
final class AppDataModel {
    let env: TidyEnvironment
    var entries: [AppDataEntry] = []
    var scanning = false
    var scanned = false
    var progressPath = ""
    var selection: Set<URL> = []
    var lastResult: CleanResult?
    var working = false
    var search = ""
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var visible: [AppDataEntry] {
        search.isEmpty ? entries : entries.filter {
            $0.name.localizedCaseInsensitiveContains(search) || ($0.ownerName ?? "").localizedCaseInsensitiveContains(search)
        }
    }
    var selected: [AppDataEntry] { entries.filter { selection.contains($0.url) } }
    var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }

    func scan(settings: TidySettings) {
        task?.cancel()
        scanning = true; selection = []
        let finder = AppDataFinder(env: env)
        let minimum = Int64(max(1, settings.appDataMinimumMB)) * 1_000_000
        let exclusions = settings.exclusionURLs
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) {
                try await finder.scan(minimumBytes: minimum, exclusions: exclusions) { path in
                    Task { @MainActor [weak self] in self?.progressPath = path }
                }
            }.value
            guard let self else { return }
            if let found { self.entries = found }
            self.scanning = false; self.scanned = true
        }
    }

    func cancel() { task?.cancel(); scanning = false }

    func trashSelected(model: AppModel) {
        let picked = selected.map(\.picked)
        guard !picked.isEmpty else { return }
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(picked, origin: .appData, context: .explorer, settings: settings)
            guard let self else { return }
            self.lastResult = result; self.working = false
            if !settings.dryRun {
                let gone = Set(result.entry.items.map(\.originalPath))
                self.entries.removeAll { gone.contains((PathValidator.realPath($0.url) ?? $0.url).path) }
            }
            self.selection = []
            await model.loadHistory(); await model.refreshDisk()
        }
    }
}

// MARK: - Downloads

enum DownloadFilter: String, CaseIterable, Identifiable {
    case all, clutter, installers, old, folders
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "Everything".tr
        case .clutter: "Likely clutter".tr
        case .installers: "Installers".tr
        case .old: "Older than 3 months".tr
        case .folders: "Folders".tr
        }
    }
}

@Observable
@MainActor
final class DownloadsModel {
    let env: TidyEnvironment
    var items: [DownloadItem] = []
    var scanning = false
    var scanned = false
    var selection: Set<URL> = []
    var filter: DownloadFilter = .all
    var lastResult: CleanResult?
    var working = false
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var visible: [DownloadItem] {
        items.filter { item in
            switch filter {
            case .all: true
            case .clutter: item.hints.contains { $0.hasPrefix("Copy") || $0.hasPrefix("Numbered") || $0.hasPrefix("Already") }
            case .installers: item.hints.contains("Installer")
            case .old: item.hints.contains("Older than 3 months")
            case .folders: item.isFolder
            }
        }
    }
    var selected: [DownloadItem] { items.filter { selection.contains($0.url) } }
    var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.bytes } }

    func scan(exclusions: [URL]) {
        task?.cancel()
        scanning = true; selection = []
        let scanner = DownloadsScanner(env: env)
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) {
                try await scanner.scan(exclusions: exclusions)
            }.value
            guard let self else { return }
            if let found { self.items = found }
            self.scanning = false; self.scanned = true
        }
    }

    func trashSelected(model: AppModel) {
        let picked = selected.map(\.picked)
        guard !picked.isEmpty else { return }
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(picked, origin: .downloads, context: .userPicked, settings: settings)
            guard let self else { return }
            self.lastResult = result; self.working = false
            if !settings.dryRun {
                let gone = Set(result.entry.items.map(\.originalPath))
                self.items.removeAll { gone.contains((PathValidator.realPath($0.url) ?? $0.url).path) }
            }
            self.selection = []
            await model.loadHistory(); await model.refreshDisk()
        }
    }
}

// MARK: - Developer Tools & Extras

struct ToolPreview {
    var available = true
    var note: String?
    var text = ""
    var bytes: Int64?
    var loading = false
    var loaded = false
}

@Observable
@MainActor
final class DevToolsModel {
    let env: TidyEnvironment
    var versions: [DevVersion] = []
    var strays: [StrayItem] = []
    var snapshots: [String] = []
    var previews: [String: ToolPreview] = [:]
    var devData: [DevDataItem] = []
    var scanning = false
    var scanned = false
    var versionSelection: Set<URL> = []
    var straySelection: Set<URL> = []
    var lastResult: CleanResult?
    var actionMessage: String?
    var runningAction: String?
    var working = false
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var selectedVersions: [DevVersion] { versions.filter { versionSelection.contains($0.url) } }
    var selectedStrays: [StrayItem] { strays.filter { straySelection.contains($0.url) && $0.canTrash } }

    func scan() {
        task?.cancel()
        scanning = true; versionSelection = []; straySelection = []
        let env = self.env
        task = Task { [weak self] in
            let data = await Task.detached(priority: .userInitiated) { DevDataTracker(env: env).measure() }.value
            self?.devData = data
            let found = await Task.detached(priority: .userInitiated) { () -> ([DevVersion], [StrayItem], [String]) in
                let v = (try? await DevVersionFinder(env: env).scan()) ?? []
                let s = (try? await StrayFinder(env: env).scan()) ?? []
                let snaps = env.isLive ? ToolRunner.localSnapshots() : []
                return (v, s, snaps)
            }.value
            guard let self else { return }
            self.versions = found.0; self.strays = found.1; self.snapshots = found.2
            self.scanning = false; self.scanned = true
        }
    }

    func preview(_ action: ToolAction) {
        guard previews[action.id]?.loading != true else { return }
        var p = ToolPreview(); p.loading = true
        previews[action.id] = p
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> ToolPreview in
                var p = ToolPreview()
                guard ToolRunner.isAvailable(action.tool) else {
                    p.available = false; p.note = String(localized: "\(action.tool) is not installed on this Mac."); p.loaded = true; return p
                }
                if action.tool == "docker", !ToolRunner.dockerIsRunning() {
                    p.available = false; p.note = "Docker is not running. Open Docker Desktop, then check again.".tr; p.loaded = true; return p
                }
                let out = ToolRunner.run(action.tool, action.previewArguments, timeout: 120)
                p.text = out.text; p.bytes = out.bytes; p.loaded = true
                if !out.ok { p.available = false; p.note = "The preview failed. See the output below.".tr }
                return p
            }.value
            self?.previews[action.id] = result
        }
    }

    func run(_ action: ToolAction, model: AppModel) {
        guard runningAction == nil else { return }
        if model.settings.dryRun {
            actionMessage = String(localized: "Practice mode is on, so “\(action.title)” was not run.")
            return
        }
        if CleanGate.isLocked { actionMessage = CleanGate.reason; return }
        runningAction = action.id
        let previewBytes = previews[action.id]?.bytes
        Task { [weak self] in
            let out = await Task.detached(priority: .userInitiated) {
                ToolRunner.run(action.tool, action.runArguments, timeout: 600)
            }.value
            guard let self else { return }
            self.runningAction = nil
            let freed = out.bytes ?? (action.previewIsReport ? nil : previewBytes) ?? 0
            if out.ok {
                let record = HistoryItem(title: action.title, originalPath: "\(action.tool) \(action.runArguments.joined(separator: " "))",
                                         trashPath: nil, mode: .permanent, bytes: freed, category: nil)
                let entry = HistoryEntry(date: Date(), origin: .devTools, dryRun: false, items: [record],
                                         freedPermanently: freed, movedToTrash: 0, measuredFreeChange: nil, skippedCount: 0)
                try? await model.history.append(entry)
                self.actionMessage = String(localized: "Done. \(freed > 0 ? ByteFormat.string(freed) + " freed." : "Finished.")")
                self.previews[action.id] = nil
                await model.loadHistory(); await model.refreshDisk()
            } else {
                self.actionMessage = String(localized: "The command failed: \(out.text.suffix(300))")
            }
        }
    }

    func trashVersions(model: AppModel) { trash(selectedVersions.map(\.picked), model: model) { [weak self] gone in
        self?.versions.removeAll { gone.contains((PathValidator.realPath($0.url) ?? $0.url).path) }; self?.versionSelection = []
    } }

    func trashStrays(model: AppModel) { trash(selectedStrays.map(\.picked), model: model) { [weak self] gone in
        self?.strays.removeAll { gone.contains((PathValidator.realPath($0.url) ?? $0.url).path) }; self?.straySelection = []
    } }

    private func trash(_ picked: [PickedFile], model: AppModel, removed: @escaping (Set<String>) -> Void) {
        guard !picked.isEmpty else { return }
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(picked, origin: .devTools, context: .explorer, settings: settings)
            guard let self else { return }
            self.lastResult = result; self.working = false
            if !settings.dryRun { removed(Set(result.entry.items.map(\.originalPath))) }
            await model.loadHistory(); await model.refreshDisk()
        }
    }
}

// MARK: - System (administrator)

@Observable
@MainActor
final class AdminModel {
    let env: TidyEnvironment
    var items: [AdminItem] = []
    var scanning = false
    var scanned = false
    var selection: Set<String> = []
    var alsoPurge = false
    var running = false
    var message: String?
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var selected: [AdminItem] { items.filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    func scan() {
        task?.cancel()
        scanning = true; selection = []
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) { try await AdminScanner().scan() }.value
            guard let self else { return }
            if let found { self.items = found }
            self.scanning = false; self.scanned = true
        }
    }

    func run(model: AppModel) {
        let chosen = selected
        guard !chosen.isEmpty || alsoPurge, !running else { return }
        if model.settings.dryRun {
            message = String(localized: "Practice mode is on, so nothing was removed. \(chosen.count) items would be removed after you approve with your password.")
            return
        }
        if CleanGate.isLocked { message = CleanGate.reason; return }
        let built: (script: String, ids: [String])
        do { built = try AdminScript.build(chosen, purge: alsoPurge) }
        catch { message = String(localized: "Tidy refused one item: \((error as? AdminViolation)?.description ?? error.localizedDescription). Scan again."); return }
        running = true
        let before = DiskInfo.read(volume: env.volume)
        let outcome = AdminRunner.run(script: built.script, ids: built.ids)
        running = false
        if outcome.cancelled { message = "Cancelled. Nothing was removed.".tr; return }
        if let error = outcome.error { message = String(localized: "macOS could not run it: \(error)"); return }
        let done = chosen.filter { outcome.succeeded.contains($0.id) }
        let freed = done.reduce(Int64(0)) { $0 + $1.bytes }
        Task {
            let after = DiskInfo.read(volume: env.volume)
            let record = done.map {
                HistoryItem(title: $0.kind.title + ": " + $0.name, originalPath: $0.url?.path ?? $0.name,
                            trashPath: nil, mode: .permanent, bytes: $0.bytes, category: nil)
            }
            if !record.isEmpty {
                let entry = HistoryEntry(date: Date(), origin: .admin, dryRun: false, items: record, freedPermanently: freed,
                                         movedToTrash: 0, measuredFreeChange: before.flatMap { b in after.map { $0.freeNow - b.freeNow } },
                                         skippedCount: chosen.count - done.count)
                try? await model.history.append(entry)
            }
            let failed = chosen.count - done.count
            message = String(localized: "Removed \(done.count) items (\(ByteFormat.string(freed))).") + (failed > 0 ? String(localized: " \(failed) could not be removed (macOS protected or in use).") : "")
                + (alsoPurge ? (outcome.succeeded.contains("purge") ? " Memory cache purged." : " Purge failed.") : "")
            items.removeAll { outcome.succeeded.contains($0.id) }
            selection = []
            await model.loadHistory(); await model.refreshDisk()
        }
    }
}

// MARK: - Performance

@Observable
@MainActor
final class PerformanceModel {
    let env: TidyEnvironment
    private let sampler = SystemSampler()
    var snapshot: SystemSnapshot?
    var topCPU: [ProcessUsage] = []
    var topMemory: [ProcessUsage] = []
    var startup: [StartupItem] = []
    var smart = ""
    var message: String?
    var busy: String?
    private var loop: Task<Void, Never>?
    private var cpuHistory: [Double] = []
    var cpuTrend: [Double] { cpuHistory }

    init(env: TidyEnvironment) { self.env = env }

    func start() {
        guard loop == nil else { return }
        let sampler = self.sampler
        let env = self.env
        loop = Task { [weak self] in
            _ = sampler.sample()                       // first sample primes the CPU counters
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { break }
                let snap = sampler.sample()
                let procs = tick % 2 == 0 ? await Task.detached { ProcessLister.top() }.value : nil
                var items: [StartupItem]?, smart: String?
                if tick == 0 {
                    items = await Task.detached { StartupManager.list(env: env) }.value
                    smart = await Task.detached { DiskHealth.smartStatus() }.value
                }
                guard let self else { return }
                self.snapshot = snap
                if let busy = snap.cpu?.busy { self.cpuHistory.append(busy); self.cpuHistory = Array(self.cpuHistory.suffix(60)) }
                if let procs { self.topCPU = procs.byCPU; self.topMemory = procs.byMemory }
                if let items { self.startup = items }
                if let smart { self.smart = smart }
                tick += 1
            }
        }
    }

    func stop() { loop?.cancel(); loop = nil }

    func quit(_ process: ProcessUsage) {
        guard let path = process.appPath,
              let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleURL?.path == path }) else {
            message = String(localized: "\(process.name) is not an app Tidy can ask to quit. Use Activity Monitor for background processes.")
            return
        }
        // A normal quit request: the app can still ask you to save.
        app.terminate()
        message = String(localized: "Asked \(process.name) to quit. If it has unsaved work it will ask you first.")
    }

    func setStartup(_ item: StartupItem, enabled: Bool, model: AppModel) {
        if model.settings.dryRun { message = "Practice mode is on, so nothing was changed.".tr; return }
        let env = self.env
        Task { [weak self] in
            let out = await Task.detached { StartupManager.setEnabled(item, enabled: enabled, env: env) }.value
            guard let self else { return }
            self.startup = await Task.detached { StartupManager.list(env: env) }.value
            self.message = out.ok ? String(localized: "\(item.label) is now \(enabled ? "on" : "off"). It takes full effect at the next login.") : String(localized: "macOS reported: \(out.text.isEmpty ? "no details" : out.text)")
        }
    }

    func run(_ action: MaintenanceAction, model: AppModel) {
        guard busy == nil else { return }
        if model.settings.dryRun { message = String(localized: "Practice mode is on, so “\(action.title)” was not run."); return }
        busy = action.id
        if action.needsAdmin {
            guard let script = MaintenanceRunner.adminScript(for: action) else { busy = nil; return }
            let outcome = AdminRunner.run(script: script, ids: [action.id])
            busy = nil
            if outcome.cancelled { message = "Cancelled.".tr }
            else if let error = outcome.error { message = String(localized: "macOS could not run it: \(error)") }
            else { message = outcome.succeeded.contains(action.id) ? String(localized: "Done: \(action.title).") : "It did not finish. macOS may have blocked it.".tr }
        } else {
            Task { [weak self] in
                let out = await Task.detached { MaintenanceRunner.run(action) }.value
                self?.busy = nil
                self?.message = out.ok ? String(localized: "Done: \(action.title).") : String(localized: "It did not finish: \(out.text.suffix(200))")
            }
        }
    }
}

// MARK: - Monitor

@Observable
@MainActor
final class MonitorModel {
    let env: TidyEnvironment
    let tracker: GrowthTracker
    private let sampler = SystemSampler()
    var snapshots: [GrowthSnapshot] = []
    var measuring = false
    var progress: (Int, Int) = (0, 0)
    var live: SystemSnapshot?
    private var loop: Task<Void, Never>?
    private var highPressureChecks = 0
    private var lastShown: [MonitorAlert: Date] = [:]
    private var lastChange: (from: Date, to: Date, items: [GrowthChange])?
    /// False: compare with the first measurement. True: with the one before the latest.
    var compareWithPrevious = false
    var change: (from: Date, to: Date, items: [GrowthChange])? {
        GrowthTracker.changes(in: snapshots, minimumBytes: 50 * 1024 * 1024, sinceLast: compareWithPrevious)
    }

    init(env: TidyEnvironment) {
        self.env = env
        tracker = GrowthTracker(env: env)
    }

    /// Runs for the life of the app (the menu bar keeps it alive).
    func start(model: AppModel) {
        guard loop == nil else { return }
        let sampler = self.sampler
        loop = Task { [weak self] in
            _ = sampler.sample()
            if let self { self.snapshots = await self.tracker.all() }
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(model.settings.menuBarLiveStats ? 3 : 120))
                guard let self else { return }
                self.live = sampler.sample()
                tick += 1
                if tick % 40 == 0 || tick == 1 { self.checkAlerts(model: model) }   // about every 2 minutes, or 80 at the slow rate
                if tick == 5 { self.dailySnapshotIfDue(model: model) }
            }
        }
    }

    private func dailySnapshotIfDue(model: AppModel) {
        let today = Calendar.current.startOfDay(for: Date())
        if let last = snapshots.last, Calendar.current.startOfDay(for: last.date) == today { return }
        measure(model: model)
    }

    func measure(model: AppModel) {
        guard !measuring else { return }
        measuring = true; progress = (0, 0)
        let env = self.env, tracker = self.tracker
        Task { [weak self] in
            _ = await Task.detached(priority: .utility) { await tracker.takeSnapshot(env: env) { done, total in
                Task { @MainActor [weak self] in self?.progress = (done, total) }
            } }.value
            guard let self else { return }
            self.snapshots = await tracker.all()
            self.measuring = false
        }
    }

    private func checkAlerts(model: AppModel) {
        guard model.settings.alertsEnabled, model.settings.notificationsEnabled, let live else { return }
        let level = live.memory?.pressureLevel ?? 1
        highPressureChecks = level >= 2 ? highPressureChecks + 1 : 0
        let samples = model.freeSpaceSamples
        let yesterday = samples.last(where: { $0.day < Calendar.current.startOfDay(for: Date()) })?.available
        let input = AlertInput(memoryPressureLevel: level, consecutiveHighPressureChecks: highPressureChecks,
                               thermalSerious: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue,
                               uptime: live.uptime, availableNow: model.disk?.available, available24hAgo: yesterday)
        let now = Date()
        for alert in AlertPolicy.decide(input, lastShown: lastShown, now: now) {
            lastShown[alert] = now
            Notifier.post(title: alert.title, body: AlertPolicy.body(for: alert, input: input))
        }
    }
}

// MARK: - License

@Observable
@MainActor
final class LicenseModel {
    private let store: LicenseStore
    var state: LicenseState
    var entry = ""
    var message: String?

    init(env: TidyEnvironment) {
        store = LicenseStore(env: env)
        state = store.state()
        CleanGate.set(locked: state == .trialEnded)
    }

    /// Re-reads the license and trial (called when the app becomes active).
    func refresh() {
        state = store.state()
        CleanGate.set(locked: state == .trialEnded)
    }

    var isLocked: Bool { state == .trialEnded }

    func activate() {
        do {
            let p = try store.activate(entry)
            state = .licensed(p); entry = ""; CleanGate.set(locked: false)
            message = String(localized: "Thank you, \(p.name). Tidy is activated.")
        } catch { message = (error as? LicenseError)?.description ?? error.localizedDescription }
    }

    func deactivate() { store.deactivate(); refresh(); message = "License removed from this Mac.".tr }

    var summary: String {
        switch state {
        case .licensed(let p): String(localized: "Licensed to \(p.name) (\(p.email))") + (p.expires.map { String(localized: ", until \($0.formatted(date: .abbreviated, time: .omitted))") } ?? "")
        case .trial(let d): String(localized: "Free trial: \(d) day\(plural(d)) left")
        case .trialEnded: "Free trial ended".tr
        }
    }
}
