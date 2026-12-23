import Foundation

private func real(_ url: URL) -> URL { PathValidator.realPath(url) ?? url }

/// Advanced Scan only. Walks the places apps keep data in (Application
/// Support, Containers, Group Containers, Logs, ~/.cache) and finds folders
/// that are made by the app itself and rebuilt on demand: caches, shader
/// caches, logs, crash dumps and saved window state. Never touches databases,
/// logins, settings or documents. Always Review: nothing is pre-ticked.
public struct DeepCacheRule: JunkRule {
    public let id = "deep.caches"
    public let category = CategoryID.appCaches
    public let title = "Deep search for app-made files"
    public let tier = Tier.review
    public let explanation = Explanation(
        what: "Cache, log and crash-report folders that an app creates by itself.",
        ifDeleted: "The app creates them again when needed. Your files, logins and settings are not touched.",
        recreation: .automatically)

    /// Folder name (lowercased) -> short plain label.
    static let kinds: [String: String] = [
        "cache": "temporary files", "caches": "temporary files", "code cache": "temporary files",
        "gpucache": "graphics cache", "shadercache": "graphics cache", "grshadercache": "graphics cache",
        "dawngraphitecache": "graphics cache", "dawnwebgpucache": "graphics cache", "graphitedawncache": "graphics cache",
        "dawncache": "graphics cache", "component_crx_cache": "extension downloads",
        "extensions_crx_cache": "extension downloads", "cachedextensionvsixs": "extension downloads",
        "cacheddata": "temporary files", "cachedprofilesdata": "temporary files", "cachedimages": "temporary files",
        "media cache": "temporary files", "service worker cache": "temporary files",
        "optimization_guide_model_store": "downloaded helper models", "blob_storage": "temporary files",
        "crashpad": "crash reports", "crash reports": "crash reports", "crashes": "crash reports",
        "crashdumps": "crash reports", "logs": "activity logs", "log": "activity logs",
        "tmp": "scratch files", "temp": "scratch files", "_logs": "activity logs"
    ]

    static let suffixKinds: [String: String] = [".savedstate": "window restore data"]

    /// Never entered or listed.
    static let skippedApps: [String] = [
        "com.apple.*", "Tidy", "local.tidy.*", "MobileSync", "AddressBook", "CloudDocs", "CallHistory*",
        "*keychain*", "*password*", "1Password*", "com.agilebits.*", "com.bitwarden.*", "com.lastpass.*",
        "Google Drive*", "Dropbox*", "OneDrive*", "iCloud*", "FileProvider*", "Knowledge", "Mail", "Messages"
    ]

    static let maxDepth = 4

    /// Kinds whose folder name alone is weak proof ("tmp", "log"): they are
    /// left alone when they hold a database.
    static let guardedKinds: Set<String> = ["scratch files", "activity logs"]

    static func holdsDatabase(_ folder: URL) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return true }
        return names.contains { name in
            let lower = name.lowercased()
            return ["sqlite", "sqlite3", "db", "ldb", "realm"].contains((lower as NSString).pathExtension)
                || lower == "current" || lower.hasPrefix("manifest-")
        }
    }

    public init() {}

    public var advancedOnly: Bool { true }

    func roots(_ env: TidyEnvironment) -> [URL] {
        [env.homePath("Library/Application Support"), env.homePath("Library/Logs"),
         env.homePath("Library/Saved Application State"), env.homePath("Library/Containers"),
         env.homePath("Library/Group Containers"), env.homePath(".cache"), env.homePath(".npm"),
         env.homePath(".local/share")]
    }

    public func allowedRoots(env: TidyEnvironment, settings: TidySettings) -> [AllowedRoot] {
        roots(env).map { AllowedRoot($0) }
    }

    static func kind(of name: String) -> String? {
        let lower = name.lowercased()
        if let k = kinds[lower] { return k }
        for (suffix, k) in suffixKinds where lower.hasSuffix(suffix) { return k }
        return nil
    }

    static func skipped(_ name: String) -> Bool {
        name.hasPrefix(".") && name != ".cache" ? true : skippedApps.contains { PathPattern.match($0, name) }
    }

    public func candidates(_ ctx: ScanContext) throws -> RuleOutput {
        let fm = FileManager.default
        var result: [Candidate] = []
        for root in roots(ctx.env) {
            guard let owners = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            let rootName = root.lastPathComponent
            for owner in owners.sorted() where !DeepCacheRule.skipped(owner) {
                try Task.checkCancellation()
                let ownerURL = root.appendingPathComponent(owner)
                guard PathPattern.isRealDirectory(ownerURL) else { continue }
                // Logs / saved state: the entries themselves are the things.
                if rootName == "Logs" || rootName == "Saved Application State" {
                    let label = rootName == "Logs" ? "activity logs" : "window restore data"
                    if !ctx.claimed.overlaps(ownerURL), !FileSizer.isCloudOnly(ownerURL) {
                        result.append(Candidate(url: ownerURL, title: "\(owner) · \(label)", subtitle: "~/Library/\(rootName)"))
                    }
                    continue
                }
                walk(ownerURL, owner: owner, depth: 1, ctx: ctx, into: &result)
            }
        }
        return RuleOutput(candidates: result)
    }

    private func walk(_ folder: URL, owner: String, depth: Int, ctx: ScanContext, into result: inout [Candidate]) {
        guard depth <= DeepCacheRule.maxDepth,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names.sorted() where !name.hasPrefix(".") || name == ".cache" {
            let url = folder.appendingPathComponent(name)
            guard PathPattern.isRealDirectory(url) else { continue }
            let lower = name.lowercased()
            if lower == "node_modules" || lower == ".git" || lower == "projects" || lower == "project" { continue }
            if let kind = DeepCacheRule.kind(of: name) {
                if ctx.claimed.overlaps(url) || FileSizer.isCloudOnly(url) { continue }
                if DeepCacheRule.guardedKinds.contains(kind), DeepCacheRule.holdsDatabase(url) { continue }
                result.append(Candidate(url: url, title: "\(DeepCacheRule.ownerName(owner)) · \(kind)",
                                        subtitle: folder.path.replacingOccurrences(of: ctx.env.home.path, with: "~")))
                continue   // do not go inside a match
            }
            walk(url, owner: owner, depth: depth + 1, ctx: ctx, into: &result)
        }
    }

    static func ownerName(_ raw: String) -> String { raw }

    /// The top-level folder (app name or bundle id) the item belongs to.
    func owner(of url: URL, env: TidyEnvironment) -> String? {
        let u = real(url)
        for root in roots(env) {
            let r = real(root)
            guard u.isStrictDescendant(of: r) else { continue }
            let comps = u.tidyComponents.dropFirst(r.tidyComponents.count)
            guard let first = comps.first else { return nil }
            // Containers: the owner is the bundle id folder.
            return first.replacingOccurrences(of: ".savedState", with: "")
        }
        return nil
    }

    public func blockingApp(for url: URL, ctx: ScanContext) -> String? {
        guard let owner = owner(of: url, env: ctx.env) else { return nil }
        let candidates = [owner, owner.replacingOccurrences(of: "group.", with: "")]
        // Group container ids start with a team id (ABCDE12345.group.x): also try the tail.
        let tailed = owner.split(separator: ".").dropFirst().joined(separator: ".")
        return (candidates + [tailed]).first { !$0.isEmpty && ctx.processes.ownsCacheFolder(named: $0) }
    }

    public func blockReason(for url: URL, newestModification: Date?, ctx: ScanContext) -> String? {
        if let app = blockingApp(for: url, ctx: ctx) { return String(localized: "\(app) is running") }
        if ctx.openFiles.anyOpen(at: url) { return "A file inside is open".tr }
        if let newest = newestModification {
            let age = ctx.now.timeIntervalSince(newest)
            if age < 600 { return "In use right now".tr }
            if DeepCacheRule.kind(of: url.lastPathComponent) == "scratch files", age < 86_400 {
                return "Changed today; wait a day".tr
            }
        }
        return nil
    }

    public func stillMatches(_ url: URL, ctx: ScanContext) -> Bool {
        guard let owner = owner(of: url, env: ctx.env), !DeepCacheRule.skipped(owner) else { return false }
        let parent = real(url).deletingLastPathComponent()
        let isLogEntry = ["Logs", "Saved Application State"].contains { parent.isSamePath(as: real(ctx.env.homePath("Library/" + $0))) }
        guard isLogEntry || DeepCacheRule.kind(of: url.lastPathComponent) != nil else { return false }
        if let kind = DeepCacheRule.kind(of: url.lastPathComponent),
           DeepCacheRule.guardedKinds.contains(kind), DeepCacheRule.holdsDatabase(url) { return false }
        let lowered = real(url).tidyComponents.map { $0.lowercased() }
        return !lowered.contains("node_modules") && !lowered.contains(".git")
    }
}
