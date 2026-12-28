import Foundation

public struct RemovableApp: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let bundleID: String
    public var bytes: Int64
    public var caches: [URL]
    public var cacheBytes: Int64
}

public enum UninstallError: Error, Equatable {
    case locked, notRemovable, running, failed(String)

    public var message: String {
        switch self {
        case .locked: CleanGate.reason
        case .notRemovable: "Tidy does not remove this app.".tr
        case .running: "This app is running. Quit it first.".tr
        case .failed(let why): why
        }
    }
}

/// Moves an app the user chose, and its caches, to the Trash. Documents,
/// settings and app data are left where they are.
public struct Uninstaller: Sendable {
    public let env: TidyEnvironment
    public let history: HistoryStore

    public init(env: TidyEnvironment, history: HistoryStore) {
        self.env = env
        self.history = history
    }

    public func apps() -> [RemovableApp] {
        let fm = FileManager.default
        var urls: [URL] = []
        for folder in env.applicationFolders {
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let url = folder.appendingPathComponent(name)
                if name.hasSuffix(".app") {
                    urls.append(url)
                } else if PathPattern.isRealDirectory(url) {
                    urls += ((try? fm.contentsOfDirectory(atPath: url.path)) ?? [])
                        .filter { $0.hasSuffix(".app") }.map { url.appendingPathComponent($0) }
                }
            }
        }
        return urls.compactMap { url -> RemovableApp? in
            guard removable(url), let id = bundleID(url) else { return nil }
            return RemovableApp(url: url, name: url.deletingPathExtension().lastPathComponent,
                                bundleID: id, bytes: 0, caches: [], cacheBytes: 0)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Sizes and caches, filled in after the list is on screen.
    public func measured(_ app: RemovableApp) -> RemovableApp {
        var app = app
        app.bytes = FileSizer.measure(app.url).bytes
        app.caches = caches(of: app)
        app.cacheBytes = app.caches.reduce(0) { $0 + FileSizer.measure($1).bytes }
        return app
    }

    func caches(of app: RemovableApp) -> [URL] {
        let installed = Blueprint.installedApps(env: env)
        let entries = Blueprint.bundled.entries(installed: [app.bundleID: app.name]).filter { entry in
            // A cache shared with another installed app stays.
            entry.apps.contains(app.bundleID)
                && !entry.apps.contains { $0 != app.bundleID && installed[$0] != nil }
        }
        var found: [URL] = []
        for pattern in entries.flatMap(\.patterns) {
            for url in PathPattern(pattern).expand(env)
            where CacheGuard.permits(url, env: env) && !found.contains(where: { url.isSameOrDescendant(of: $0) }) {
                found.append(url)
            }
        }
        return found
    }

    func bundleID(_ url: URL) -> String? {
        NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleIdentifier"] as? String
    }

    /// A real .app folder in an Applications folder, not Apple's and not Tidy.
    func removable(_ url: URL) -> Bool {
        guard url.pathExtension == "app", PathPattern.isRealDirectory(url), let id = bundleID(url)?.lowercased(),
              !id.hasPrefix("com.apple."), !id.hasPrefix("developer.apple."), !id.contains("tidy") else { return false }
        let parent = url.deletingLastPathComponent()
        return env.applicationFolders.contains {
            parent.path == $0.path || parent.deletingLastPathComponent().path == $0.path && parent.pathExtension != "app"
        }
    }

    public func uninstall(_ app: RemovableApp, settings: TidySettings,
                          processes: ProcessSnapshot? = nil) async throws -> HistoryEntry {
        if CleanGate.isLocked && !settings.dryRun { throw UninstallError.locked }
        guard removable(app.url), bundleID(app.url) == app.bundleID else { throw UninstallError.notRemovable }
        let running = processes ?? (env.isLive ? ProcessSnapshot.capture() : .empty)
        if running.isRunning(bundleID: app.bundleID) { throw UninstallError.running }

        var done: [HistoryItem] = []
        var total: Int64 = 0
        var skipped = 0
        for (index, url) in ([app.url] + caches(of: app)).enumerated() {
            let size = FileSizer.measure(url).bytes
            var record = HistoryItem(title: index == 0 ? app.name : "\(app.name) · \(url.lastPathComponent)",
                                     originalPath: url.path, trashPath: nil, mode: .trash,
                                     bytes: size, category: .appCaches)
            if !settings.dryRun {
                do {
                    var resulting: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                    record.trashPath = (resulting as URL?)?.path
                } catch {
                    // Nothing has moved yet if the app itself cannot.
                    if index == 0 { throw UninstallError.failed(error.localizedDescription) }
                    skipped += 1
                    continue
                }
            }
            done.append(record)
            total += size
        }
        let entry = HistoryEntry(date: Date(), origin: .apps, dryRun: settings.dryRun, items: done,
                                 freedPermanently: 0, movedToTrash: total,
                                 measuredFreeChange: nil, skippedCount: skipped)
        try? await history.append(entry)
        return entry
    }
}
