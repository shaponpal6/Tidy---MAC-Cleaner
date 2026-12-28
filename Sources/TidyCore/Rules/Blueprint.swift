import Foundation

/// The list of where each app keeps its caches (Resources/cache-blueprint.json).
/// Tidy looks nowhere else.
public struct Blueprint: Codable, Sendable {
    public struct Entry: Codable, Sendable {
        public var id: String
        public var name: String
        /// Bundle IDs. Empty for command line tools.
        public var apps: [String]
        public var category: CategoryID
        public var processes: [String]
        public var paths: [String]?
        /// Folder names in Application Support of apps built like a browser.
        public var electron: [String]?
        /// Browser folders whose profiles each have their own cache.
        public var chromium: [String]?
        /// Big downloads: listed, but not ticked.
        public var large: Bool?

        public var patterns: [String] {
            var all = paths ?? []
            let support = "~/Library/Application Support/"
            for name in CacheGuard.appCacheNames {
                for app in electron ?? [] {
                    all.append(support + app + "/" + name)
                    all.append(support + app + "/Partitions/*/" + name)
                }
                for browser in chromium ?? [] {
                    all.append(support + browser + "/" + name)
                    all.append(support + browser + "/*/" + name)
                }
            }
            return all
        }
    }

    public var version: Int
    public var entries: [Entry]

    /// The file inside the app; the source folder when run by tests.
    /// A missing or broken file means Tidy finds nothing, never more.
    public static let bundled: Blueprint = {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../Resources/cache-blueprint.json")
        let url = Bundle.main.url(forResource: "cache-blueprint", withExtension: "json") ?? source
        guard let data = try? Data(contentsOf: url),
              let blueprint = try? JSONDecoder().decode(Blueprint.self, from: data) else {
            return Blueprint(version: 0, entries: [])
        }
        return blueprint
    }()

    /// Bundle IDs of the apps in the Applications folders.
    public static func installedApps(env: TidyEnvironment) -> [String: String] {
        let fm = FileManager.default
        var found: [String: String] = [:]
        var folders = env.applicationFolders
        while let folder = folders.popLast() {
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                let url = folder.appendingPathComponent(name)
                if name.hasSuffix(".app") {
                    let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                    if let id = plist?["CFBundleIdentifier"] as? String { found[id] = String(name.dropLast(4)) }
                } else if env.applicationFolders.contains(folder) && PathPattern.isRealDirectory(url) {
                    folders.append(url) // one level down, such as /Applications/Utilities
                }
            }
        }
        return found
    }

    /// Apps the list does not name: every Application Support folder gets the
    /// cache folders browser-like apps make, so nothing on this Mac is missed.
    /// Only names that are never used for real data.
    public func discovered(env: TidyEnvironment) -> [Entry] {
        let known = Set(entries.flatMap { ($0.electron ?? []) + ($0.chromium ?? []) }
            .compactMap { $0.split(separator: "/").first.map { $0.lowercased() } })
        let support = env.homePath("Library/Application Support")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []
        let caches = CacheGuard.appCacheNames.filter { $0 != "Cache" } + ["Cache/Cache_Data"]
        return names.sorted().filter { name in
            !name.hasPrefix(".") && !name.hasPrefix("com.apple.") && name != "Tidy"
                && !known.contains(name.lowercased()) && !PathPattern.hasWildcard(name)
                && PathPattern.isRealDirectory(support.appendingPathComponent(name))
        }.map { name in
            Entry(id: "found." + name, name: name, apps: [], category: .appCaches, processes: [name.lowercased()],
                  paths: caches.map { "~/Library/Application Support/\(name)/\($0)" })
        }
    }

    /// Entries that apply to this Mac: tools, installed apps, and for every
    /// other installed app the two places macOS gives each app for its cache.
    public func entries(installed: [String: String]) -> [Entry] {
        var result = entries.filter { $0.apps.isEmpty || $0.apps.contains { installed[$0] != nil } }
        let known = Set(entries.flatMap(\.apps))
        for (id, name) in installed.sorted(by: { $0.key < $1.key }) where !known.contains(id) {
            result.append(Entry(id: id, name: name, apps: [id], category: .appCaches, processes: [name],
                                paths: ["~/Library/Caches/\(id)", "~/Library/Containers/\(id)/Data/Library/Caches/*"]))
        }
        return result
    }
}
