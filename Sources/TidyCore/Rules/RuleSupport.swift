import Foundation
import Darwin

/// Everything a rule may look at while scanning.
public struct ScanContext: Sendable {
    public let env: TidyEnvironment
    public let settings: TidySettings
    public let processes: ProcessSnapshot
    public let openFiles: OpenFilesSnapshot
    public let now: Date
    public let claimed: ClaimedPaths

    public init(env: TidyEnvironment, settings: TidySettings, processes: ProcessSnapshot,
                openFiles: OpenFilesSnapshot, now: Date = Date(), claimed: ClaimedPaths = ClaimedPaths()) {
        self.env = env
        self.settings = settings
        self.processes = processes
        self.openFiles = openFiles
        self.now = now
        self.claimed = claimed
    }
}

/// Paths already listed by a more specific rule, so the general cache rule
/// does not list them a second time.
public final class ClaimedPaths: @unchecked Sendable {
    private var paths: [URL] = []
    private let lock = NSLock()
    public init() {}

    func add(_ url: URL) { lock.lock(); paths.append(url); lock.unlock() }

    /// True if `url` is claimed, inside a claimed path, or contains one.
    func overlaps(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return paths.contains { url.isSameOrDescendant(of: $0) || $0.isSameOrDescendant(of: url) }
    }
}

/// One thing a rule found, before it is measured.
public struct Candidate: Sendable {
    public var url: URL
    public var title: String
    public var subtitle: String
    public var blockedReason: String?

    public init(url: URL, title: String? = nil, subtitle: String = "", blockedReason: String? = nil) {
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.subtitle = subtitle
        self.blockedReason = blockedReason
    }
}

public struct RuleOutput: Sendable {
    public var candidates: [Candidate] = []
    public var folderRequest: FolderRequest?
    public init(candidates: [Candidate] = [], folderRequest: FolderRequest? = nil) {
        self.candidates = candidates
        self.folderRequest = folderRequest
    }
}

/// A junk category rule. Each category in the plan is one or more rules,
/// so new ones can be added without touching the engine.
public protocol JunkRule: Sendable {
    var id: String { get }
    var category: CategoryID { get }
    var title: String { get }
    var tier: Tier { get }
    var explanation: Explanation { get }

    /// Folders this rule may clean inside (the allowlist, safety rule 1).
    func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot]
    /// What the rule finds on disk.
    func candidates(_ ctx: ScanContext) throws -> RuleOutput
    /// Tier for a found item (some large caches move from Safe to Review).
    func tier(for url: URL, size: Int64) -> Tier
    /// Why an item cannot be cleaned right now, or nil. Called at scan time
    /// and again right before the delete.
    func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String?
    /// Re-checks, right before the delete, that the path still belongs to
    /// this rule.
    func stillMatches(_ url: URL, ctx: ScanContext) -> Bool
    /// Normally follows the tier.
    var deletionOverride: DeletionMode? { get }
    /// True when the age check needs a fresh measurement at clean time.
    var needsFreshAgeCheck: Bool { get }
    /// When an item is blocked because an app is running, a name pattern for
    /// that app (see `OwnerMatch`), so the user can choose to quit it.
    func blockingApp(for url: URL, ctx: ScanContext) -> String?
    /// True for rules that only run in an Advanced Scan.
    var advancedOnly: Bool { get }
}

public extension JunkRule {
    func tier(for url: URL, size: Int64) -> Tier { tier }
    var deletionOverride: DeletionMode? { nil }
    var needsFreshAgeCheck: Bool { false }
    var advancedOnly: Bool { false }
    func blockingApp(for url: URL, ctx: ScanContext) -> String? { nil }
}

// MARK: - Path patterns

/// A path with placeholders and wildcards:
///   `~` home, `$TMPDIR` the user temp folder, `$CACHEDIR` the user cache folder.
/// Each `*`, `?` or `[...]` matches inside one path component only.
public struct PathPattern: Sendable, Hashable {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }

    func resolved(_ env: TidyEnvironment) -> [String] {
        var path = raw
        if path.hasPrefix("~/") { path = env.home.path + String(path.dropFirst(1)) }
        else if path == "~" { path = env.home.path }
        path = path.replacingOccurrences(of: "$TMPDIR", with: env.userTempDirectory.path)
        path = path.replacingOccurrences(of: "$CACHEDIR", with: env.userCacheDirectory.path)
        return path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }

    static func hasWildcard(_ component: String) -> Bool {
        component.contains("*") || component.contains("?") || component.contains("[")
    }

    /// The folder this pattern lives in: everything before the first
    /// wildcard component, or the parent when there is no wildcard.
    public func root(_ env: TidyEnvironment) -> URL {
        let parts = resolved(env)
        var fixed: [String] = []
        for part in parts {
            if PathPattern.hasWildcard(part) { break }
            fixed.append(part)
        }
        if fixed.count == parts.count { fixed.removeLast() }
        return URL(fileURLWithPath: "/" + fixed.joined(separator: "/"))
    }

    /// All existing paths that match. Never follows symlinked folders while
    /// expanding, and never descends into iCloud placeholders.
    public func expand(_ env: TidyEnvironment) -> [URL] {
        let parts = resolved(env)
        var current = [URL(fileURLWithPath: "/")]
        let fm = FileManager.default
        for (index, part) in parts.enumerated() {
            let isLast = index == parts.count - 1
            var next: [URL] = []
            for base in current {
                if PathPattern.hasWildcard(part) {
                    guard let children = try? fm.contentsOfDirectory(atPath: base.path) else { continue }
                    for child in children where PathPattern.match(part, child) {
                        let url = base.appendingPathComponent(child)
                        if !isLast && !PathPattern.isRealDirectory(url) { continue }
                        next.append(url)
                    }
                } else {
                    let url = base.appendingPathComponent(part)
                    var info = stat()
                    guard stat(url.path, &info) == 0 else { continue }
                    if !isLast && (info.st_mode & S_IFMT) != S_IFDIR { continue }
                    next.append(url)
                }
            }
            current = next
            if current.isEmpty { return [] }
        }
        return current.filter { !FileSizer.isCloudOnly($0) }
    }

    /// Does `url` match this pattern, component by component?
    public func matches(_ url: URL, env: TidyEnvironment) -> Bool {
        let parts = resolved(env)
        let comps = url.tidyComponents
        guard parts.count == comps.count else { return false }
        for (pattern, component) in zip(parts, comps) {
            if PathPattern.hasWildcard(pattern) {
                if !PathPattern.match(pattern, component) { return false }
            } else if pattern.lowercased() != component.lowercased() {
                return false
            }
        }
        return true
    }

    /// Like `matches`, but also accepts the path after symlinks in the
    /// pattern's root were resolved (for example /var vs /private/var).
    public func matchesResolvingRoot(_ url: URL, env: TidyEnvironment) -> Bool {
        if matches(url, env: env) { return true }
        let parts = resolved(env)
        let base = self.root(env)
        let realRoot = PathValidator.realPath(base) ?? base
        let rest = Array(parts.suffix(parts.count - base.tidyComponents.count))
        for candidate in [url, PathValidator.realPath(url) ?? url] {
            guard candidate.isStrictDescendant(of: realRoot) else { continue }
            let tail = Array(candidate.tidyComponents.dropFirst(realRoot.tidyComponents.count))
            guard tail.count == rest.count else { continue }
            let ok = zip(rest, tail).allSatisfy { pattern, component in
                PathPattern.hasWildcard(pattern) ? PathPattern.match(pattern, component)
                    : pattern.lowercased() == component.lowercased()
            }
            if ok { return true }
        }
        return false
    }

    /// Case-insensitive shell-style match of one component.
    public static func match(_ pattern: String, _ name: String) -> Bool {
        fnmatch(pattern, name, FNM_CASEFOLD | FNM_PERIOD) == 0
    }

    static func isRealDirectory(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFDIR && info.st_flags & FileSizer.datalessFlag == 0
    }
}

// MARK: - Owner checks

/// Matches an owner pattern from a rule against a running app. Used by the
/// app to offer "Quit app and scan again"; it never quits anything itself.
public enum OwnerMatch {
    /// `pattern` is either a glob ("google chrome", "com.adobe.*") or a cache
    /// folder name ("com.tinyspeck.slackmacgap", "Slack").
    public static func matches(_ pattern: String, bundleID: String?, name: String?, executable: String?) -> Bool {
        let p = pattern.lowercased()
        let values = [bundleID, name, executable].compactMap { $0?.lowercased() }
        for value in values {
            if PathPattern.match(p, value) { return true }
            if !PathPattern.hasWildcard(p) && p.hasPrefix(value + ".") { return true }
        }
        return false
    }
}

enum OwnerCheck {
    /// Owners are glob patterns matched against running executable names,
    /// app names and bundle IDs (all lowercased). Returns the running app's
    /// own name (or ID) that matched, so messages name the real app.
    static func runningOwner(_ owners: [String], in processes: ProcessSnapshot) -> String? {
        for owner in owners {
            let pattern = owner.lowercased()
            if let name = processes.bundleNames.sorted().first(where: { PathPattern.match(pattern, $0) }) { return name }
            if let id = processes.bundleIdentifiers.sorted().first(where: { PathPattern.match(pattern, $0) }) { return id }
            if let exe = processes.executableNames.sorted().first(where: { PathPattern.match(pattern, $0) }) { return exe }
        }
        return nil
    }

    /// "google chrome" -> "Google Chrome", "com.adobe.*" -> "com.adobe.*".
    static func displayName(_ owner: String) -> String {
        if owner.contains(".") || PathPattern.hasWildcard(owner) { return owner }
        return owner.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

// MARK: - PathRule

/// A data-driven rule: a list of path patterns plus the conditions under
/// which a match may be cleaned. Most categories are built from these.
public struct PathRule: JunkRule {
    public let id: String
    public let category: CategoryID
    public let title: String
    public let tier: Tier
    public let explanation: Explanation
    public let patterns: [PathPattern]
    /// Last-component names (globs) that are never listed.
    public var excludeNames: [String] = []
    /// If any of these is running, matches are blocked (globs).
    public var owners: [String] = []
    /// Block a match whose own folder name belongs to a running app.
    public var blockIfFolderOwnerRunning = false
    /// The newest file inside must be at least this old.
    public var minimumAge: TimeInterval = 0
    /// Keep the N newest matches in each folder (by version-aware name).
    public var keepNewest = 0
    /// Matches bigger than this become Review (large download-style caches).
    public var reviewAbove: Int64?
    public var filesOnly = false
    /// Only listed by a Deep Scan.
    public var advancedOnly = false
    public var allowsPersonalFolder = false
    public var forbiddenComponents: [String] = []
    public var deletionOverride: DeletionMode?
    /// For apps that let users move their cache: if no pattern root exists
    /// but one of these app globs is installed, ask the user for the folder.
    public var locate: (apps: [String], appName: String, hint: String)?

    public init(id: String, category: CategoryID, title: String, tier: Tier,
                explanation: Explanation, patterns: [String]) {
        self.id = id
        self.category = category
        self.title = title
        self.tier = tier
        self.explanation = explanation
        self.patterns = patterns.map(PathPattern.init)
    }

    public var needsFreshAgeCheck: Bool { minimumAge > 0 }

    private func customFolder(_ settings: TidySettings) -> URL? {
        settings.customCacheFolders[id].map { URL(fileURLWithPath: $0) }
    }

    private func effectivePatterns(_ settings: TidySettings) -> [PathPattern] {
        var result = patterns
        if let custom = customFolder(settings) { result.append(PathPattern(custom.path + "/*")) }
        return result
    }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        var roots = patterns.map {
            AllowedRoot($0.root(env), allowsPersonalFolder: allowsPersonalFolder, forbiddenComponents: forbiddenComponents)
        }
        if let custom = customFolder(settings) {
            // A folder the user chose for this app's cache counts as a
            // specifically identified cache path (safety rule 3).
            roots.append(AllowedRoot(custom, allowsPersonalFolder: true, forbiddenComponents: forbiddenComponents))
        }
        return roots
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        var found: [URL] = []
        for pattern in effectivePatterns(ctx.settings) {
            try Task.checkCancellation()
            var matches = pattern.expand(ctx.env).filter { url in
                !excludeNames.contains { PathPattern.match($0, url.lastPathComponent) }
            }
            if filesOnly { matches = matches.filter { !PathPattern.isRealDirectory($0) } }
            if keepNewest > 0 { matches = dropNewest(matches) }
            found += matches
        }
        var output = RuleOutput(candidates: found.map { Candidate(url: $0, subtitle: prettyParent($0, ctx.env)) })
        if found.isEmpty, let locate, customFolder(ctx.settings) == nil {
            let rootsExist = patterns.contains { FileManager.default.fileExists(atPath: $0.root(ctx.env).path) }
            if !rootsExist && AppLocator.isInstalled(any: locate.apps, env: ctx.env) {
                output.folderRequest = FolderRequest(ruleID: id, appName: locate.appName, hint: locate.hint)
            }
        }
        return output
    }

    public func tier(for url: URL, size: Int64) -> Tier {
        if let reviewAbove, tier == .safe, size > reviewAbove { return .review }
        return tier
    }

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        if let owner = OwnerCheck.runningOwner(owners, in: ctx.processes) { return owner }
        if blockIfFolderOwnerRunning && ctx.processes.ownsCacheFolder(named: url.lastPathComponent) {
            return url.lastPathComponent
        }
        return nil
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if let owner = OwnerCheck.runningOwner(owners, in: ctx.processes) {
            return String(localized: "\(OwnerCheck.displayName(owner)) is running")
        }
        if blockIfFolderOwnerRunning && ctx.processes.ownsCacheFolder(named: url.lastPathComponent) {
            return "The app that owns this is running".tr
        }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        if minimumAge > 0, let newest = newestModification, ctx.now.timeIntervalSince(newest) < minimumAge {
            return String(localized: "Changed too recently (\(AgeText.short(minimumAge)) minimum)")
        }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        guard !excludeNames.contains(where: { PathPattern.match($0, url.lastPathComponent) }) else { return false }
        return effectivePatterns(ctx.settings).contains { $0.matchesResolvingRoot(url, env: ctx.env) }
    }

    private func dropNewest(_ urls: [URL]) -> [URL] {
        let groups = Dictionary(grouping: urls) { $0.deletingLastPathComponent().path }
        return groups.values.flatMap { group -> [URL] in
            let sorted = group.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending
            }
            return Array(sorted.dropFirst(keepNewest))
        }
    }
}

func prettyParent(_ url: URL, _ env: TidyEnvironment) -> String {
    let parent = url.deletingLastPathComponent().path
    if parent.hasPrefix(env.home.path) { return "~" + parent.dropFirst(env.home.path.count) }
    if parent.hasPrefix(env.userTempDirectory.path) { return "$TMPDIR" + parent.dropFirst(env.userTempDirectory.path.count) }
    return parent
}

enum AgeText {
    static func short(_ interval: TimeInterval) -> String {
        if interval >= 86_400 { return "\(Int(interval / 86_400)) d" }
        if interval >= 3_600 { return "\(Int(interval / 3_600)) h" }
        return "\(Int(interval / 60)) min"
    }
}

/// Finds installed apps by name glob, in the Applications folders.
public enum AppLocator {
    public static func isInstalled(any globs: [String], env: TidyEnvironment) -> Bool {
        let fm = FileManager.default
        for folder in env.applicationFolders {
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names {
                if globs.contains(where: { PathPattern.match($0, name) }) { return true }
                // Adobe installs into a vendor folder: /Applications/Adobe Premiere Pro 2025/...
                let sub = folder.appendingPathComponent(name)
                if PathPattern.isRealDirectory(sub), !name.hasSuffix(".app"),
                   let inner = try? fm.contentsOfDirectory(atPath: sub.path),
                   inner.contains(where: { innerName in globs.contains { PathPattern.match($0, innerName) } }) {
                    return true
                }
            }
        }
        return false
    }
}
