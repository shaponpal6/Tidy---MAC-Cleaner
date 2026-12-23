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

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        ctx.processes.ownsCacheFolder(named: url.lastPathComponent) ? url.lastPathComponent : nil
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if ctx.processes.ownsCacheFolder(named: url.lastPathComponent) { return "The app that owns this is running".tr }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        // Written to in the last 10 minutes: likely in use by a background tool.
        if let newest = newestModification, ctx.now.timeIntervalSince(newest) < 600 {
            return "In use right now".tr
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

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        OwnerCheck.runningOwner(owners, in: ctx.processes)
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if let owner = OwnerCheck.runningOwner(owners, in: ctx.processes) { return String(localized: "\(owner) is running") }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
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

/// Project build files: node_modules, vendor, target, Pods and similar
/// folders inside projects nobody changed in 30 days. Review only, because a
/// project needs an install or build step before it runs again.
public struct ProjectArtifactsRule: JunkRule {
    public let id = "projects.buildArtifacts"
    public let category = CategoryID.projects
    public let title = "Build files of idle projects"
    public let tier = Tier.review
    public let explanation = Explanation(
        what: "Downloaded packages and build output inside a project you have not changed for the number of days set in Settings.",
        ifDeleted: "Moved to the Trash. Your code is never touched. Run the install or build command (npm install, composer install, pod install, cargo build...) before the project runs again.",
        recreation: .onNextUse)

    public static let idleDays: Double = 30

    /// Folder name -> files that must sit next to it, so a folder only counts
    /// when it really belongs to that kind of project.
    static let artifacts: [String: [String]] = [
        "node_modules": ["package.json"],
        ".next": ["package.json"],
        ".nuxt": ["package.json"],
        ".svelte-kit": ["package.json"],
        ".parcel-cache": ["package.json"],
        ".turbo": ["package.json"],
        ".angular": ["angular.json"],
        "vendor": ["composer.json"],
        "target": ["Cargo.toml", "pom.xml"],
        "Pods": ["Podfile"],
        ".build": ["Package.swift"],
        ".dart_tool": ["pubspec.yaml"],
        "build": ["pubspec.yaml", "build.gradle", "build.gradle.kts"],
        ".gradle": ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"],
        ".venv": ["pyproject.toml", "requirements.txt", "setup.py"],
        "venv": ["pyproject.toml", "requirements.txt", "setup.py"]
    ]

    /// The command that brings each folder back, shown as the subtitle.
    static let restoreHint: [String: String] = [
        "node_modules": "npm install", "vendor": "composer install", "Pods": "pod install",
        "target": "cargo build / mvn package", ".build": "swift build", ".dart_tool": "flutter pub get",
        ".venv": "pip install", "venv": "pip install"
    ]

    /// Folders that might be committed to git (for example a WordPress
    /// plugin's vendor folder). They are only listed when .gitignore names them.
    static let mayBeCommitted: Set<String> = ["vendor", "build", "Pods", "target"]

    /// Where projects usually live. Only these are searched, seven levels deep.
    static let defaultProjectFolders = ["Developer", "Projects", "projects", "Code", "code", "dev", "Dev",
                                        "src", "Sites", "Local Sites", "Herd", "www", "htdocs", "GitHub",
                                        "repos", "Repos", "workspace", "Workspace", "Documents", "Desktop",
                                        "Work", "work"]

    /// Never searched into: big data folders that hold no projects.
    static let skippedFolders: Set<String> = ["library", "applications", "uploads", "dist", "coverage",
                                              "photos library.photoslibrary", "movies", "music"]

    public init() {}

    func searchRoots(_ env: TidyEnvironment, settings: TidySettings) -> [URL] {
        // Every normal folder in the home folder is searched, not only
        // well-known names, because people keep projects anywhere.
        let homeFolders = ((try? FileManager.default.contentsOfDirectory(atPath: env.home.path)) ?? [])
            .filter { !$0.hasPrefix(".") && !ProjectArtifactsRule.skippedFolders.contains($0.lowercased())
                && !["pictures", "public", "downloads"].contains($0.lowercased()) }
            .map { env.homePath($0) }
            .filter { PathPattern.isRealDirectory($0) }
        return ProjectArtifactsRule.defaultProjectFolders.map { env.homePath($0) } + homeFolders
            + settings.projectFolders.map { URL(fileURLWithPath: $0) }
    }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        // Build folders may live in Documents or Desktop: named, rebuildable
        // folders, so they are a specifically identified exception (safety rule 3).
        searchRoots(env, settings: settings).map { AllowedRoot($0, allowsPersonalFolder: true) }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        var result: [Candidate] = []
        var seen = Set<String>()
        for base in searchRoots(ctx.env, settings: ctx.settings) {
            guard PathPattern.isRealDirectory(base) else { continue }
            let real = (PathValidator.realPath(base) ?? base).path.lowercased()
            // Skip a folder already searched, or one inside another search root.
            guard !seen.contains(where: { real == $0 || real.hasPrefix($0 + "/") }) else { continue }
            seen.insert(real)
            try search(base, depth: 0, into: &result, ctx: ctx)
        }
        return RuleOutput(candidates: result)
    }

    private func search(_ folder: URL, depth: Int, into result: inout [Candidate], ctx: ScanContext) throws {
        try Task.checkCancellation()
        guard depth <= 7 else { return }
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in children {
            let url = folder.appendingPathComponent(name)
            if ProjectArtifactsRule.matches(url) {
                guard PathPattern.isRealDirectory(url) else { continue }
                let project = folder.lastPathComponent
                let hint = ProjectArtifactsRule.restoreHint[name].map { " · then \($0)" } ?? ""
                result.append(Candidate(url: url, title: "\(project) · \(name)",
                                        subtitle: prettyParent(url, ctx.env) + hint))
                continue
            }
            if name.hasPrefix(".") { continue }
            guard PathPattern.isRealDirectory(url) else { continue }
            if ProjectArtifactsRule.artifacts[name] != nil { continue }   // e.g. a vendor folder with no composer.json
            let ext = url.pathExtension.lowercased()
            if PathValidator.packageExtensions.contains(ext) { continue }
            if ProjectArtifactsRule.skippedFolders.contains(name.lowercased()) { continue }
            try search(url, depth: depth + 1, into: &result, ctx: ctx)
        }
    }

    /// True when `url` is a build folder of a known kind with its project file
    /// next to it, and is not something that may be committed to git.
    static func matches(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard let markers = artifacts[name] else { return false }
        let project = url.deletingLastPathComponent()
        let fm = FileManager.default
        guard markers.contains(where: { fm.fileExists(atPath: project.appendingPathComponent($0).path) }) else {
            return false
        }
        if mayBeCommitted.contains(name) && fm.fileExists(atPath: project.appendingPathComponent(".git").path) {
            return gitIgnores(name, in: project)
        }
        return true
    }

    /// A simple read of the project's .gitignore: does a line name the folder?
    static func gitIgnores(_ name: String, in project: URL) -> Bool {
        guard let text = try? String(contentsOf: project.appendingPathComponent(".gitignore"), encoding: .utf8) else {
            return false
        }
        let wanted: Set<String> = [name, "/" + name, name + "/", "/" + name + "/", name + "/*", "/" + name + "/*"]
        return text.split(whereSeparator: \.isNewline).contains { line in
            wanted.contains(line.trimmingCharacters(in: .whitespaces))
        }
    }

    public var needsFreshAgeCheck: Bool { true }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        // The project's own files, not the packages, decide if it is idle.
        let project = url.deletingLastPathComponent()
        let idleDays = Double(ctx.settings.projectIdleDays)
        if idleDays > 0, let touched = ProjectArtifactsRule.projectLastTouched(project),
           ctx.now.timeIntervalSince(touched) < idleDays * 86_400 {
            return String(localized: "Project changed in the last \(Int(idleDays)) days")
        }
        return nil
    }

    /// Newest modification among the project's top-level files (not build folders).
    static func projectLastTouched(_ project: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let children = try? FileManager.default.contentsOfDirectory(at: project, includingPropertiesForKeys: keys) else {
            return nil
        }
        return children
            .filter { artifacts[$0.lastPathComponent] == nil && $0.lastPathComponent != ".DS_Store" }
            .compactMap { try? $0.resourceValues(forKeys: Set(keys)).contentModificationDate }
            .max()
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        ProjectArtifactsRule.matches(url)
    }
}
