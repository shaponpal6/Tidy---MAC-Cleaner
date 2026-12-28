import Foundation

/// One file or folder on the "where did the space go" page.
public struct SpaceItem: Identifiable, Sendable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
    public let isFolder: Bool
    /// Set when this is a cache Tidy knows, the only kind it may remove.
    public let cache: JunkItem?
}

/// Sizes of the places apps and tools fill up. Looking only: your documents,
/// downloads and project folders are not among these places.
public struct SpaceMap: Sendable {
    public let env: TidyEnvironment
    let rules: [any JunkRule]

    public init(env: TidyEnvironment) {
        self.env = env
        self.rules = RuleCatalog.rules(env: env)
    }

    public var places: [URL] {
        let home = ["Library/Application Support", "Library/Group Containers", "Library/Containers",
                    "Library/Caches", "Library/Logs", "Library/Developer", "Library/Android",
                    ".gradle", ".npm", ".cache", ".m2", ".claude"].map { env.homePath($0) }
        return (home + env.applicationFolders).filter { PathPattern.isRealDirectory($0) }
    }

    /// The biggest things directly inside `folder`, or the places themselves.
    public func items(in folder: URL?, limit: Int = 60) async -> [SpaceItem] {
        let urls: [URL]
        if let folder {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            urls = names.map { folder.appendingPathComponent($0) }
        } else {
            urls = places
        }
        let processes = env.isLive ? ProcessSnapshot.capture() : .empty
        let found = await withTaskGroup(of: SpaceItem?.self) { group in
            for url in urls {
                group.addTask {
                    guard !Task.isCancelled, !FileSizer.isCloudOnly(url) else { return nil }
                    let size = FileSizer.measure(url)
                    guard size.bytes >= 1_000_000 else { return nil }
                    return SpaceItem(url: url, bytes: size.bytes, isFolder: PathPattern.isRealDirectory(url),
                                     cache: cacheItem(url, bytes: size.bytes, processes: processes))
                }
            }
            var all: [SpaceItem] = []
            for await item in group { if let item { all.append(item) } }
            return all
        }
        return Array(found.sorted { $0.bytes > $1.bytes }.prefix(limit))
    }

    func cacheItem(_ url: URL, bytes: Int64, processes: ProcessSnapshot) -> JunkItem? {
        guard CacheGuard.permits(url, env: env) else { return nil }
        let ctx = ScanContext(env: env, settings: TidySettings(), processes: processes, openFiles: .empty)
        guard let rule = rules.first(where: { $0.stillMatches(url, ctx: ctx) }) else { return nil }
        return JunkItem(url: url, ruleID: rule.id, category: rule.category,
                        tier: rule.tier(for: url, size: bytes), title: rule.title,
                        subtitle: url.path, allocatedSize: bytes, fileCount: 0, newestModification: nil,
                        explanation: rule.explanation, identity: FileIdentity.of(url),
                        blockedReason: rule.blockReason(for: url, newestModification: nil, ctx: ctx),
                        blockedOwner: rule.blockingApp(for: url, ctx: ctx))
    }
}
