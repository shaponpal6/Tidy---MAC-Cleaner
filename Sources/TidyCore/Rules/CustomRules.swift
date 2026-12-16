import Foundation

/// General: caches in ~/Library/Caches that no more specific rule claimed.
/// Running apps are skipped; Apple's own system caches are left alone; big
/// download-style caches become Review instead of Safe.
public struct GeneralCachesRule: JunkRule {
    public let id = "general.userCaches"
    public let category = CategoryID.general
    public let title = "App caches"
    public let tier = Tier.safe
    public let explanation = Explanation(
        what: "Temporary files apps keep to load things faster.",
        ifDeleted: "The app rebuilds what it needs; the first launch may be a little slower.",
        recreation: .automatically)

    /// Above this size a cache is treated as download-style and goes to Review.
    public static let reviewAbove: Int64 = 1_000_000_000

    /// Name fragments of updater and download caches (re-downloading them is
    /// costly), which go to Review.
    static let downloadStyle = ["shipit", "updater", "update", "installer", "squirrel", "sparkle", "download"]

    /// Folders that belong to the system or hold data, not caches.
    static let skipped: [String] = [
        "com.apple.*", "CloudKit", "FamilyCircle", "GeoServices", "Tidy", "local.tidy.*",
        "*keychain*", "*password*", "1Password*", "com.agilebits.*", "com.bitwarden.*",
        "com.lastpass.*", "*.savedState", "Metadata", "storeassetd", "com.crashlytics*"
    ]

    public init() {}

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        [AllowedRoot(env.homePath("Library/Caches"))]
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let folder = ctx.env.homePath("Library/Caches")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return RuleOutput() }
        var result: [Candidate] = []
        for name in names.sorted() {
            try Task.checkCancellation()
            if name.hasPrefix(".") { continue }
            if GeneralCachesRule.skipped.contains(where: { PathPattern.match($0, name) }) { continue }
            let url = folder.appendingPathComponent(name)
            if ctx.claimed.overlaps(url) { continue }
            if FileSizer.isCloudOnly(url) { continue }
            result.append(Candidate(url: url, title: name, subtitle: "~/Library/Caches"))
        }
        return RuleOutput(candidates: result)
    }

    public func tier(for url: URL, size: Int64) -> Tier {
        let name = url.lastPathComponent.lowercased()
        if size > GeneralCachesRule.reviewAbove { return .review }
        if GeneralCachesRule.downloadStyle.contains(where: { name.contains($0) }) { return .review }
        return .safe
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if ctx.processes.ownsCacheFolder(named: url.lastPathComponent) { return "The app that owns this is running" }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open" }
        // Written to in the last 10 minutes: likely in use by a background tool.
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < 600 {
            return "In use right now"
        }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        let folder = PathValidator.realPath(ctx.env.homePath("Library/Caches")) ?? ctx.env.homePath("Library/Caches")
        let real = PathValidator.realPath(url) ?? url
        guard real.deletingLastPathComponent().isSamePath(as: folder) else { return false }
        return !GeneralCachesRule.skipped.contains { PathPattern.match($0, real.lastPathComponent) }
    }
}

/// Xcode & iOS: simulator devices whose iOS runtime is no longer installed.
/// These can never boot again ("unavailable" in `xcrun simctl list`).
public struct UnavailableSimulatorsRule: JunkRule {
    public let id = "xcode.unavailableSimulators"
    public let category = CategoryID.xcodeIOS
    public let title = "Unavailable simulators"
    public let tier = Tier.safe
    public let explanation = Explanation(
        what: "Simulator devices for an iOS version that is no longer installed.",
        ifDeleted: "Nothing you can still use is lost; these devices can no longer start.",
        recreation: .never)

    let owners = ["simulator", "com.apple.coresimulator.coresimulatorservice", "xcode", "xcodebuild"]

    public init() {}

    func devicesFolder(_ env: TidyEnvironment) -> URL { env.homePath("Library/Developer/CoreSimulator/Devices") }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        [AllowedRoot(devicesFolder(env))]
    }

    /// Runtime identifiers installed on this Mac.
    func installedRuntimes(_ env: TidyEnvironment) -> Set<String> {
        var folders = [URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Profiles/Runtimes"),
                       env.homePath("Library/Developer/CoreSimulator/Profiles/Runtimes")]
        // Xcode 15+ mounts runtimes from disk images.
        let volumes = URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes")
        if let mounted = try? FileManager.default.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil) {
            folders += mounted.map { $0.appendingPathComponent("Library/Developer/CoreSimulator/Profiles/Runtimes") }
        }
        var ids = Set<String>()
        for folder in folders {
            guard let runtimes = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for runtime in runtimes where runtime.pathExtension == "simruntime" {
                if let id = Bundle(url: runtime)?.bundleIdentifier { ids.insert(id) }
            }
        }
        return ids
    }

    func runtime(of device: URL) -> String? {
        let plist = device.appendingPathComponent("device.plist")
        guard let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return dict["runtime"] as? String
    }

    func deviceName(_ device: URL) -> String {
        let plist = device.appendingPathComponent("device.plist")
        guard let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return device.lastPathComponent
        }
        return dict["name"] as? String ?? device.lastPathComponent
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let installed = installedRuntimes(ctx.env)
        // If no runtime can be read at all (no permission, odd setup), list nothing.
        guard !installed.isEmpty else { return RuleOutput() }
        let folder = devicesFolder(ctx.env)
        guard let devices = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return RuleOutput()
        }
        var result: [Candidate] = []
        for device in devices where PathPattern.isRealDirectory(device) {
            guard let runtime = runtime(of: device), !installed.contains(runtime) else { continue }
            let version = runtime.components(separatedBy: ".").last ?? runtime
            result.append(Candidate(url: device, title: deviceName(device), subtitle: version.replacingOccurrences(of: "-", with: " ")))
        }
        return RuleOutput(candidates: result)
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if let owner = OwnerCheck.runningOwner(owners, in: ctx.processes) { return "\(owner) is running" }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open" }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        let folder = PathValidator.realPath(devicesFolder(ctx.env)) ?? devicesFolder(ctx.env)
        let real = PathValidator.realPath(url) ?? url
        guard real.deletingLastPathComponent().isSamePath(as: folder),
              let runtime = runtime(of: real) else { return false }
        let installed = installedRuntimes(ctx.env)
        return !installed.isEmpty && !installed.contains(runtime)
    }
}

/// Android & JS: node_modules folders of projects untouched for 30 days.
/// Review only: they are re-created with `npm install`.
public struct NodeModulesRule: JunkRule {
    public let id = "js.nodeModules"
    public let category = CategoryID.androidJS
    public let title = "node_modules of idle projects"
    public let tier = Tier.review
    public let explanation = Explanation(
        what: "Installed JavaScript packages of a project you have not changed in 30 days.",
        ifDeleted: "The project needs `npm install` (or yarn/pnpm) before it runs again. Your code is not touched.",
        recreation: .onNextUse)

    public static let idleDays: Double = 30
    /// Where projects usually live. Only these are searched, five levels deep.
    static let projectFolders = ["Developer", "Projects", "projects", "Code", "code", "dev", "Dev",
                                 "src", "Sites", "GitHub", "Documents", "Desktop", "Work", "work"]

    public init() {}

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        // node_modules may live in Documents or Desktop: a named, rebuildable
        // folder, so it is a specifically identified exception (safety rule 3).
        NodeModulesRule.projectFolders.map { AllowedRoot(env.homePath($0), allowsPersonalFolder: true) }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        var result: [Candidate] = []
        var seen = Set<String>()
        for name in NodeModulesRule.projectFolders {
            let base = ctx.env.homePath(name)
            guard PathPattern.isRealDirectory(base) else { continue }
            let real = (PathValidator.realPath(base) ?? base).path.lowercased()
            guard !seen.contains(real) else { continue }
            seen.insert(real)
            try search(base, depth: 0, into: &result, ctx: ctx)
        }
        return RuleOutput(candidates: result)
    }

    private func search(_ folder: URL, depth: Int, into result: inout [Candidate], ctx: ScanContext) throws {
        try Task.checkCancellation()
        guard depth <= 5 else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in children where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            guard PathPattern.isRealDirectory(url) else { continue }
            if name == "node_modules" {
                if fm.fileExists(atPath: folder.appendingPathComponent("package.json").path) {
                    result.append(Candidate(url: url, title: folder.lastPathComponent, subtitle: prettyParent(url, ctx.env)))
                }
                continue
            }
            let ext = url.pathExtension.lowercased()
            if PathValidator.packageExtensions.contains(ext) { continue }
            if ["library", "applications", "pods", "build", "dist", "vendor"].contains(name.lowercased()) { continue }
            try search(url, depth: depth + 1, into: &result, ctx: ctx)
        }
    }

    public var needsFreshAgeCheck: Bool { true }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if OwnerCheck.runningOwner(["node", "npm", "yarn", "pnpm", "bun"], in: ctx.processes) != nil &&
            ctx.openFiles.anyOpen(at: url) {
            return "In use by a running Node process"
        }
        // The project's own files, not the packages, decide if it is idle.
        let project = url.deletingLastPathComponent()
        if let touched = NodeModulesRule.projectLastTouched(project),
           ctx.now.timeIntervalSince(touched) < NodeModulesRule.idleDays * 86_400 {
            return "Project changed in the last \(Int(NodeModulesRule.idleDays)) days"
        }
        return nil
    }

    /// Newest modification among the project's top-level files (not node_modules).
    static func projectLastTouched(_ project: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let children = try? FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: keys) else {
            return nil
        }
        return children
            .filter { $0.lastPathComponent != "node_modules" }
            .compactMap { try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate }
            .max()
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        url.lastPathComponent == "node_modules" &&
            FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent("package.json").path)
    }
}
