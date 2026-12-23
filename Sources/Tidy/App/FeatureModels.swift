import AppKit
import SwiftUI
import TidyCore
import ServiceManagement

// MARK: - Large Files

enum SizeFilter: Int64, CaseIterable, Identifiable {
    case mb100 = 100_000_000
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000
    var id: Int64 { rawValue }
    var title: String {
        switch self { case .mb100: "100 MB+".tr; case .mb500: "500 MB+".tr; case .gb1: "1 GB+".tr }
    }
}

@Observable
@MainActor
final class LargeFilesModel {
    let env: TidyEnvironment
    var files: [LargeFile] = []
    var scanning = false
    var progressPath = ""
    var scanned = false
    var sizeFilter: SizeFilter = .mb100
    var kinds: Set<FileKind> = Set(FileKind.allCases)
    var age: AgeFilter = .any
    var search = ""
    var selection: Set<URL> = []
    var lastResult: CleanResult?
    var working = false
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var visible: [LargeFile] {
        files.filter { file in
            file.bytes >= sizeFilter.rawValue && kinds.contains(file.kind) && age.accepts(file.modified) &&
                (search.isEmpty || file.url.lastPathComponent.localizedCaseInsensitiveContains(search))
        }
    }

    var selectedFiles: [LargeFile] { files.filter { selection.contains($0.url) } }
    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.bytes } }

    func scan(exclusions: [URL]) {
        task?.cancel()
        scanning = true
        selection = []
        let scanner = LargeFileScanner(env: env)
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) {
                try await scanner.scan(minimumBytes: SizeFilter.mb100.rawValue, exclusions: exclusions) { path, _ in
                    Task { @MainActor [weak self] in self?.progressPath = path }
                }
            }.value
            guard let self else { return }
            if let found { self.files = found }
            self.scanning = false
            self.scanned = true
        }
    }

    func cancel() { task?.cancel(); scanning = false }

    func trashSelected(model: AppModel) {
        let picked = selectedFiles.map(\.picked)
        guard !picked.isEmpty else { return }
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(picked, origin: .largeFiles, context: .userPicked, settings: settings)
            guard let self else { return }
            self.lastResult = result
            self.working = false
            if !settings.dryRun {
                let removed = Set(result.entry.items.map { URL(fileURLWithPath: $0.originalPath).standardizedFileURL.path.lowercased() })
                self.files.removeAll { removed.contains((PathValidator.realPath($0.url) ?? $0.url).path.lowercased()) }
            }
            self.selection = []
            await model.loadHistory()
            await model.refreshDisk()
        }
    }
}

// MARK: - Disk Map

@Observable
@MainActor
final class DiskMapModel {
    let env: TidyEnvironment
    let mapper = DiskMapper()
    var path: [URL] = []
    var nodes: [DiskNode] = []
    var loading = false
    var selection: Set<URL> = []
    var lastResult: CleanResult?
    var working = false
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) {
        self.env = env
        path = [env.home]
    }

    var current: URL { path.last ?? env.home }

    func load(refresh: Bool = false) {
        task?.cancel()
        loading = true
        let folder = current
        let mapper = self.mapper
        task = Task { [weak self] in
            let result = (try? await mapper.children(of: folder, refresh: refresh)) ?? []
            guard let self, self.current == folder else { return }
            self.nodes = result
            self.loading = false
        }
    }

    func open(_ node: DiskNode) {
        guard node.canOpen else { return }
        path.append(node.url)
        load()
    }

    func go(to index: Int) {
        guard index < path.count else { return }
        path = Array(path.prefix(index + 1))
        load()
    }

    func goToRoot() {
        path = [URL(fileURLWithPath: "/")]
        load()
    }

    func go(toFolder url: URL) {
        path = [url]
        selection = []
        load()
    }

    var selectedNodes: [DiskNode] { nodes.filter { selection.contains($0.url) } }
    var selectedBytes: Int64 { selectedNodes.reduce(0) { $0 + $1.bytes } }

    /// Moves what the user picked to the Trash. The validator decides what is
    /// allowed; anything it refuses comes back in `lastResult.skipped`.
    func trashSelected(model: AppModel) {
        let picked = selectedNodes.map { PickedFile(url: $0.url, bytes: $0.bytes, identity: FileIdentity.of($0.url)) }
        guard !picked.isEmpty else { return }
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(picked, origin: .explorer, context: .explorer, settings: settings)
            guard let self else { return }
            self.lastResult = result
            self.working = false
            self.selection = []
            await model.loadHistory()
            await model.refreshDisk()
            if !settings.dryRun { self.load(refresh: true) }
        }
    }
}

// MARK: - Duplicates

@Observable
@MainActor
final class DuplicatesModel {
    let env: TidyEnvironment
    var roots: [URL]
    var groups: [DuplicateGroup] = []
    var selection: Set<URL> = []
    var scanning = false
    var scanned = false
    var progressPath = ""
    var lastResult: CleanResult?
    var errorMessage: String?
    var working = false
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) {
        self.env = env
        roots = [env.home]
    }

    var selectedBytes: Int64 {
        groups.flatMap(\.files).filter { selection.contains($0.url) }.reduce(0) { $0 + $1.bytes }
    }

    var reclaimable: Int64 { groups.reduce(0) { $0 + $1.reclaimable } }

    func scan(minimumMB: Int, exclusions: [URL]) {
        task?.cancel()
        scanning = true
        selection = []
        let finder = DuplicateFinder(env: env)
        let roots = self.roots
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) {
                try await finder.scan(roots: roots, minimumBytes: Int64(minimumMB) * 1_000_000, exclusions: exclusions) { path in
                    Task { @MainActor [weak self] in self?.progressPath = path }
                }
            }.value
            guard let self else { return }
            self.groups = found ?? []
            self.selectAllButKeepers()
            self.scanning = false
            self.scanned = true
        }
    }

    func cancel() { task?.cancel(); scanning = false }

    /// Pre-selects every copy except the oldest one in each group.
    func selectAllButKeepers() {
        selection = []
        for group in groups {
            let keep = group.suggestedKeeper?.url
            for file in group.files where file.url != keep { selection.insert(file.url) }
        }
    }

    func toggle(_ file: DuplicateFile, in group: DuplicateGroup) {
        if selection.contains(file.url) {
            selection.remove(file.url)
        } else {
            // Never let the last unselected copy be selected.
            let unselected = group.files.filter { !selection.contains($0.url) }
            guard unselected.count > 1 else {
                errorMessage = "At least one copy of every file is always kept.".tr
                return
            }
            selection.insert(file.url)
        }
    }

    func trashSelected(model: AppModel) {
        do {
            try DuplicateFinder.validate(selection: selection, groups: groups)
        } catch {
            errorMessage = (error as? DuplicateSelectionError)?.description ?? error.localizedDescription
            return
        }
        let files = groups.flatMap(\.files).filter { selection.contains($0.url) }
            .map { PickedFile(url: $0.url, bytes: $0.bytes, identity: $0.identity) }
        let check = DuplicateFinder.keeperCheck(selection: selection, groups: groups)
        working = true
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(files, origin: .duplicates, context: .userPicked,
                                             settings: settings, extraCheck: check)
            guard let self else { return }
            self.lastResult = result
            self.working = false
            if !settings.dryRun {
                let removed = Set(result.entry.items.map { $0.originalPath.lowercased() })
                self.groups = self.groups.compactMap { group in
                    let left = group.files.filter { !removed.contains((PathValidator.realPath($0.url) ?? $0.url).path.lowercased()) }
                    return left.count > 1 ? DuplicateGroup(id: group.id, files: left) : nil
                }
            }
            self.selection = []
            await model.loadHistory()
            await model.refreshDisk()
        }
    }
}

// MARK: - Apps

enum AppsTab: String, CaseIterable, Identifiable {
    case installed = "Installed"
    case leftovers = "Leftovers"
    case loginItems = "Login Items"
    var id: String { rawValue }
}

@Observable
@MainActor
final class AppsModel {
    let env: TidyEnvironment
    var tab: AppsTab = .installed
    var apps: [InstalledApp] = []
    var selectedApp: InstalledApp?
    var related: [AppFile] = []
    var relatedSelection: Set<URL> = []
    var leftovers: [Leftover] = []
    var leftoverSelection: Set<URL> = []
    var loginItems: [LoginItemInfo] = []
    var loading = false
    var search = ""
    var lastResult: CleanResult?
    var runningBundleIDs: Set<String> = []
    var launchAtLogin = SMAppService.mainApp.status == .enabled

    init(env: TidyEnvironment) { self.env = env }

    var filteredApps: [InstalledApp] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    func load() {
        guard !loading else { return }
        loading = true
        let inventory = AppInventory(env: env)
        Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) { await inventory.installedApps() }.value
            let leftovers = await Task.detached(priority: .utility) { inventory.leftovers(installed: apps) }.value
            let login = inventory.loginItems()
            guard let self else { return }
            self.apps = apps
            self.leftovers = leftovers
            self.loginItems = login
            self.runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier?.lowercased() })
            self.loading = false
        }
    }

    func select(_ app: InstalledApp?) {
        selectedApp = app
        related = []
        relatedSelection = []
        guard let app else { return }
        let inventory = AppInventory(env: env)
        Task { [weak self] in
            let files = await Task.detached { inventory.relatedFiles(for: app) }.value
            guard let self, self.selectedApp == app else { return }
            self.related = files
            self.relatedSelection = Set(files.map(\.url))
        }
    }

    func isRunning(_ app: InstalledApp) -> Bool { runningBundleIDs.contains(app.bundleID.lowercased()) }

    func uninstall(_ app: InstalledApp, model: AppModel) {
        guard app.canUninstall, !isRunning(app) else { return }
        var files = [PickedFile(url: app.url, title: app.name, bytes: app.bytes, identity: FileIdentity.of(app.url))]
        files += related.filter { relatedSelection.contains($0.url) }.map(\.picked)
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        Task { [weak self] in
            let result = await cleaner.trash(files, origin: .apps,
                                             context: .appRemoval(bundleID: app.bundleID, appName: app.name),
                                             settings: settings)
            guard let self else { return }
            self.lastResult = result
            self.selectedApp = nil
            self.load()
            await model.loadHistory()
        }
    }

    func trashLeftovers(model: AppModel) {
        let cleaner = Cleaner(env: env, history: model.history)
        let settings = model.settings
        let chosen = leftovers.compactMap { leftover -> (Leftover, [PickedFile])? in
            let files = leftover.files.filter { leftoverSelection.contains($0.url) }.map(\.picked)
            return files.isEmpty ? nil : (leftover, files)
        }
        Task { [weak self] in
            var last: CleanResult?
            for (leftover, files) in chosen {
                last = await cleaner.trash(files, origin: .apps,
                                           context: .appRemoval(bundleID: leftover.bundleID, appName: ""),
                                           settings: settings)
            }
            guard let self else { return }
            self.lastResult = last
            self.leftoverSelection = []
            self.load()
            await model.loadHistory()
        }
    }

    /// Registers Tidy as a login item, so reminders and the menu bar run
    /// after a restart. macOS shows its own notice and the user can turn it
    /// off in System Settings.
    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Tidy: login item change failed: \(error.localizedDescription)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Guide

@Observable
@MainActor
final class GuideModel {
    let env: TidyEnvironment
    var findings: [GuideFinding] = []
    var loading = false

    init(env: TidyEnvironment) { self.env = env }

    func load() {
        guard !loading else { return }
        loading = true
        let env = self.env
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) { await GuideCatalog.detect(env: env) }.value
            self?.findings = result
            self?.loading = false
        }
    }
}

// MARK: - Storage Audit

/// Read-only audit of ~/Library and hidden home folders. It never deletes.
@Observable
@MainActor
final class AuditModel {
    let env: TidyEnvironment
    var entries: [AuditEntry] = []
    var scanning = false
    var scanned = false
    var progressPath = ""
    var filter: AuditStatus? = nil
    var search = ""
    private var task: Task<Void, Never>?

    init(env: TidyEnvironment) { self.env = env }

    var visible: [AuditEntry] {
        entries.filter { entry in
            (filter == nil || entry.status == filter) &&
                (search.isEmpty || entry.owner.localizedCaseInsensitiveContains(search) ||
                    entry.url.path.localizedCaseInsensitiveContains(search))
        }
    }

    var visibleBytes: Int64 { visible.reduce(0) { $0 + $1.bytes } }

    func bytes(for status: AuditStatus) -> Int64 {
        entries.filter { $0.status == status }.reduce(0) { $0 + $1.bytes }
    }

    func scan() {
        task?.cancel()
        scanning = true
        let audit = StorageAudit(env: env)
        task = Task { [weak self] in
            let found = try? await Task.detached(priority: .userInitiated) {
                try await audit.run { path in
                    Task { @MainActor [weak self] in self?.progressPath = path }
                }
            }.value
            guard let self else { return }
            if let found { self.entries = found }
            self.scanning = false
            self.scanned = true
        }
    }

    func cancel() { task?.cancel(); scanning = false }
}
