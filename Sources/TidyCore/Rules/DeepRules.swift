import Foundation

// Rules added in Tidy 0.2 for a deeper scan. Each one lists items only;
// nothing is removed until the user ticks it, presses Clean and confirms.

/// Real path of a folder, for shape checks in `stillMatches`.
private func real(_ url: URL) -> URL { PathValidator.realPath(url) ?? url }

/// Components of `url` below `root`, or nil when it is not inside it.
private func tail(_ url: URL, below root: URL) -> [String]? {
    let r = real(root)
    let u = real(url)
    guard u.isStrictDescendant(of: r) else { return nil }
    return Array(u.tidyComponents.dropFirst(r.tidyComponents.count))
}

private func sameNames(_ a: [String], _ b: [String]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { $0.lowercased() == $1.lowercased() }
}

// MARK: - App Store app caches

/// Caches inside the sandbox containers of App Store apps
/// (`~/Library/Containers/<app>/Data/Library/Caches/*`) and shared group
/// containers (`~/Library/Group Containers/<group>/Library/Caches/*`).
/// Apple's own containers are left alone.
public struct ContainerCachesRule: JunkRule {
    public let id = "appCaches.containers"
    public let category = CategoryID.appCaches
    public let title = "App Store app caches"
    public let tier = Tier.safe
    public let explanation = Explanation(
        what: "Temporary files that App Store apps keep inside their own sandbox folder.",
        ifDeleted: "The app rebuilds what it needs. Documents, settings and logins inside the app are not touched.",
        recreation: .automatically)

    public init() {}

    func containers(_ env: TidyEnvironment) -> URL { env.homePath("Library/Containers") }
    func groups(_ env: TidyEnvironment) -> URL { env.homePath("Library/Group Containers") }

    static func isApple(_ owner: String) -> Bool {
        let o = owner.lowercased()
        return o.hasPrefix("com.apple.") || o.hasPrefix("group.com.apple.") || o.contains(".com.apple.")
    }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        [AllowedRoot(containers(env)), AllowedRoot(groups(env))]
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let fm = FileManager.default
        var result: [Candidate] = []
        let sources: [(URL, [String])] = [(containers(ctx.env), ["Data", "Library", "Caches"]),
                                          (groups(ctx.env), ["Library", "Caches"])]
        for (base, inner) in sources {
            guard let owners = try? fm.contentsOfDirectory(atPath: base.path) else { continue }
            for owner in owners.sorted() where !owner.hasPrefix(".") && !ContainerCachesRule.isApple(owner) {
                try Task.checkCancellation()
                var caches = base.appendingPathComponent(owner)
                for part in inner { caches.appendPathComponent(part) }
                guard PathPattern.isRealDirectory(caches),
                      let names = try? fm.contentsOfDirectory(atPath: caches.path) else { continue }
                for name in names.sorted() where !name.hasPrefix(".") {
                    if GeneralCachesRule.skipped.contains(where: { PathPattern.match($0, name) }) { continue }
                    let url = caches.appendingPathComponent(name)
                    if ctx.claimed.overlaps(url) || FileSizer.isCloudOnly(url) { continue }
                    result.append(Candidate(url: url, title: name, subtitle: owner))
                }
            }
        }
        return RuleOutput(candidates: result)
    }

    /// The container (bundle ID) or group the item belongs to.
    func owner(of url: URL, env: TidyEnvironment) -> String? {
        if let t = tail(url, below: containers(env)), t.count == 5, sameNames(Array(t[1...3]), ["Data", "Library", "Caches"]) {
            return t[0]
        }
        if let t = tail(url, below: groups(env)), t.count == 4, sameNames(Array(t[1...2]), ["Library", "Caches"]) {
            return t[0]
        }
        return nil
    }

    public func tier(for url: URL, size: Int64) -> Tier {
        let name = url.lastPathComponent.lowercased()
        if size > GeneralCachesRule.reviewAbove { return .review }
        if GeneralCachesRule.downloadStyle.contains(where: { name.contains($0) }) { return .review }
        return .safe
    }

    func runningOwner(of url: URL, ctx: ScanContext) -> String? {
        guard let owner = owner(of: url, env: ctx.env) else { return nil }
        if ctx.processes.ownsCacheFolder(named: owner) { return owner }
        // A group such as "ABCDE12345.com.example.app" or "group.com.example".
        let lower = owner.lowercased()
        if let running = ctx.processes.bundleIdentifiers.first(where: { $0.count >= 5 && lower.contains($0) }) {
            return running
        }
        return nil
    }

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        runningOwner(of: url, ctx: ctx)
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if runningOwner(of: url, ctx: ctx) != nil { return "The app that owns this is running".tr }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < 600 { return "In use right now".tr }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        guard let owner = owner(of: url, env: ctx.env), !ContainerCachesRule.isApple(owner) else { return false }
        return !GeneralCachesRule.skipped.contains { PathPattern.match($0, url.lastPathComponent) }
    }
}

// MARK: - Electron and Chromium-based apps

/// Chromium caches that Electron apps (Notion, Figma, Postman, Obsidian,
/// Claude, WhatsApp desktop and many more) keep in Application Support.
/// Only folders with Chromium's exact cache names are listed, and only when
/// the app folder really looks like a Chromium profile.
public struct ElectronCachesRule: JunkRule {
    public let id = "appCaches.electron"
    public let category = CategoryID.appCaches
    public let title = "Electron app caches"
    public let tier = Tier.safe
    public let explanation = Explanation(
        what: "Web caches of apps built with Electron or Chromium: images, scripts and graphics data they downloaded.",
        ifDeleted: "The app downloads or rebuilds them. Logins, local storage and settings are not touched.",
        recreation: .automatically)

    static let cacheNames: Set<String> = ["cache", "code cache", "gpucache", "dawngraphitecache", "dawnwebgpucache",
                                          "shadercache", "grshadercache", "graphitedawncache"]
    /// At least one of these next to the cache shows it is a Chromium profile.
    static let profileMarkers = ["Local Storage", "Network Persistent State", "Preferences", "Session Storage",
                                 "IndexedDB", "Cookies", "TransportSecurity"]

    public init() {}

    func support(_ env: TidyEnvironment) -> URL { env.homePath("Library/Application Support") }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        [AllowedRoot(support(env))]
    }

    static func isProfile(_ folder: URL) -> Bool {
        let fm = FileManager.default
        return profileMarkers.contains { fm.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let fm = FileManager.default
        let base = support(ctx.env)
        guard let apps = try? fm.contentsOfDirectory(atPath: base.path) else { return RuleOutput() }
        var result: [Candidate] = []
        for app in apps.sorted() where !app.hasPrefix(".") && !app.lowercased().hasPrefix("com.apple.") && app != "Tidy" {
            try Task.checkCancellation()
            let appFolder = base.appendingPathComponent(app)
            guard PathPattern.isRealDirectory(appFolder) else { continue }
            var profiles = [appFolder]
            let partitions = appFolder.appendingPathComponent("Partitions")
            if let names = try? fm.contentsOfDirectory(atPath: partitions.path) {
                profiles += names.filter { !$0.hasPrefix(".") }.map { partitions.appendingPathComponent($0) }
            }
            for profile in profiles where ElectronCachesRule.isProfile(profile) {
                guard let names = try? fm.contentsOfDirectory(atPath: profile.path) else { continue }
                for name in names.sorted() where ElectronCachesRule.cacheNames.contains(name.lowercased()) {
                    let url = profile.appendingPathComponent(name)
                    guard PathPattern.isRealDirectory(url), !ctx.claimed.overlaps(url) else { continue }
                    result.append(Candidate(url: url, title: "\(app) · \(name)", subtitle: "~/Library/Application Support/\(app)"))
                }
            }
        }
        return RuleOutput(candidates: result)
    }

    /// The app folder name ("Notion") for a matching item.
    func appName(of url: URL, env: TidyEnvironment) -> String? {
        guard let t = tail(url, below: support(env)) else { return nil }
        let isDirect = t.count == 2
        let isPartition = t.count == 4 && t[1].lowercased() == "partitions"
        guard isDirect || isPartition, ElectronCachesRule.cacheNames.contains(t[t.count - 1].lowercased()) else { return nil }
        return t[0]
    }

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        guard let app = appName(of: url, env: ctx.env), ctx.processes.ownsCacheFolder(named: app) else { return nil }
        return app
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if let app = blockingApp(for: url, ctx: ctx) { return String(localized: "\(app) is running") }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < 600 { return "In use right now".tr }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        guard let app = appName(of: url, env: ctx.env), !app.lowercased().hasPrefix("com.apple.") else { return false }
        return ElectronCachesRule.isProfile(url.deletingLastPathComponent())
    }
}

// MARK: - Leftovers of removed apps

/// Support files, caches, containers and settings named after an app that is
/// no longer installed. Review only and never pre-ticked: the user decides.
public struct LeftoversRule: JunkRule {
    public let id = "leftovers.removedApps"
    public let category = CategoryID.leftovers
    public let title = "Leftovers of removed apps"
    public let tier = Tier.review
    public let explanation = Explanation(
        what: "Settings, caches and support files of an app that is no longer in your Applications folders.",
        ifDeleted: "Moved to the Trash. If you install the app again, it starts fresh, as on its first launch.",
        recreation: .never)

    /// Anything used in this period is not offered.
    public static let idleDays: Double = 30

    private let known = KnownApps()

    public init() {}

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        AppInventory.leftoverLocations.map { AllowedRoot(env.homePath($0.0)) }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let inventory = AppInventory(env: ctx.env)
        let ids = known.ids(inventory)
        var result: [Candidate] = []
        for entry in inventory.leftoverEntries(knownIDs: ids) {
            try Task.checkCancellation()
            if ctx.claimed.overlaps(entry.url) || FileSizer.isCloudOnly(entry.url) { continue }
            if ctx.processes.bundleIdentifiers.contains(where: { entry.bundleID == $0 || entry.bundleID.hasPrefix($0 + ".") || $0.hasPrefix(entry.bundleID + ".") }) {
                continue
            }
            result.append(Candidate(url: entry.url, title: "\(LeftoversRule.friendlyName(entry.bundleID)) · \(entry.kind)",
                                    subtitle: entry.bundleID))
        }
        return RuleOutput(candidates: result)
    }

    /// "com.spotify.client" -> "Spotify", "us.zoom.xos" -> "Zoom".
    static func friendlyName(_ id: String) -> String {
        let generic: Set<String> = ["client", "app", "mac", "macos", "osx", "xos", "desktop", "helper", "agent", "main"]
        let parts = id.split(separator: ".").map(String.init).dropFirst()
        let pick = parts.reversed().first { !generic.contains($0.lowercased()) && $0.count > 2 } ?? parts.last ?? id
        return pick.prefix(1).uppercased() + pick.dropFirst()
    }

    public var needsFreshAgeCheck: Bool { true }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < LeftoversRule.idleDays * 86_400 {
            return String(localized: "Used in the last \(Int(LeftoversRule.idleDays)) days, so the app may still be around")
        }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        let parent = real(url.deletingLastPathComponent())
        let inLocation = AppInventory.leftoverLocations.contains { parent.isSamePath(as: real(ctx.env.homePath($0.0))) }
        guard inLocation, let id = AppInventory.bundleID(fromSupportName: url.lastPathComponent) else { return false }
        let inventory = AppInventory(env: ctx.env)
        if AppInventory.isKnown(id, in: known.ids(inventory)) { return false }
        if ctx.env.isLive && AppInventory.launchServicesKnows(id) { return false }
        return true
    }
}

/// Installed bundle IDs, read once a minute at most (a clean checks many items).
final class KnownApps: @unchecked Sendable {
    private var cached: Set<String> = []
    private var readAt: Date?
    private var home: URL?
    private let lock = NSLock()

    func ids(_ inventory: AppInventory) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        if let readAt, home == inventory.env.home, Date().timeIntervalSince(readAt) < 60 { return cached }
        cached = inventory.installedBundleIDs()
        readAt = Date()
        home = inventory.env.home
        return cached
    }
}

// MARK: - iPhone and iPad backups

/// Device backups made by Finder (or iTunes) in MobileSync. Each is named by
/// device and date so the user can keep the newest one.
public struct IOSBackupsRule: JunkRule {
    public let id = "ios.backups"
    public let category = CategoryID.iosDevices
    public let title = "iPhone and iPad backups"
    public let tier = Tier.review
    public let explanation = Explanation(
        what: "A full backup of an iPhone or iPad made with Finder or iTunes.",
        ifDeleted: "Moved to the Trash. That device can no longer be restored from this backup. Keep the newest backup unless the device backs up to iCloud.",
        recreation: .never)

    public init() {}

    func folder(_ env: TidyEnvironment) -> URL { env.homePath("Library/Application Support/MobileSync/Backup") }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        [AllowedRoot(folder(env))]
    }

    static func info(_ backup: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: backup.appendingPathComponent("Info.plist")) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    static func isBackup(_ url: URL) -> Bool {
        let fm = FileManager.default
        return ["Info.plist", "Manifest.plist", "Manifest.db"].contains {
            fm.fileExists(atPath: url.appendingPathComponent($0).path)
        }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let base = folder(ctx.env)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return RuleOutput() }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        var result: [Candidate] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = base.appendingPathComponent(name)
            guard PathPattern.isRealDirectory(url), IOSBackupsRule.isBackup(url) else { continue }
            let info = IOSBackupsRule.info(url) ?? [:]
            let device = (info["Device Name"] as? String) ?? (info["Display Name"] as? String) ?? "Device"
            let product = (info["Product Type"] as? String).map { " (\($0))" } ?? ""
            let date = (info["Last Backup Date"] as? Date).map { "Backed up \(formatter.string(from: $0))" } ?? "Backup date unknown"
            result.append(Candidate(url: url, title: "\(device) backup\(product)", subtitle: date))
        }
        return RuleOutput(candidates: result)
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if ctx.openFiles.anyOpen(at: url) { return "A backup is in progress".tr }
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < 3_600 { return "A backup is in progress".tr }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        real(url.deletingLastPathComponent()).isSamePath(as: real(folder(ctx.env))) && IOSBackupsRule.isBackup(url)
    }
}
