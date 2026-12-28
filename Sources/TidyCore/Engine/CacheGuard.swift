import Foundation

/// The last lock before anything is removed. It is written in code, apart from
/// the blueprint file, so a mistake there can never reach a real file.
/// Only cache, log and build-cache places pass. Everything else (documents,
/// projects, downloads, app settings, profiles) is refused.
public enum CacheGuard {
    /// Folder names apps built on Chromium use for throwaway copies.
    public static let appCacheNames = ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache",
                                       "DawnWebGPUCache", "CachedData", "ShaderCache", "GrShaderCache",
                                       "GraphiteDawnCache", "component_crx_cache",
                                       "Cache.noindex", "CachedExtensionVSIXs"]

    /// Each item at or inside one of these, relative to home, may be removed.
    static let places = [
        "Library/Caches/*", "Library/Logs/*",
        "Library/Containers/*/Data/Library/Caches/*", "Library/Group Containers/*/Library/Caches/*",
        "Library/Developer/Xcode/DerivedData/*", "Library/Developer/CoreSimulator/Caches/*",
        ".npm/_cacache", ".npm/_npx", ".npm/_logs",
        ".gradle/caches/*", ".gradle/daemon/*/*.log", ".gradle/wrapper/dists/*",
        ".cache/prisma", ".cache/firebase", ".composer/cache", ".bun/install/cache", ".cargo/registry/cache",
        ".cache/uv", ".cache/huggingface/hub", ".android/cache", ".yarn/berry/cache",
        ".expo/schema-cache", ".expo/native-modules-cache", ".wp-cli/cache/*"
    ]

    public static func permits(_ url: URL, env: TidyEnvironment) -> Bool {
        let target = (PathValidator.realPath(url) ?? url).pathComponents
        let home = (PathValidator.realPath(env.home) ?? env.home).pathComponents
        guard target.count > home.count, Array(target.prefix(home.count)) == home else { return false }
        let relative = Array(target.dropFirst(home.count))
        // Tidy's own record of what it removed is never removed.
        if relative.starts(with: ["Library", "Logs", "Tidy"]) { return false }

        for place in places {
            let shape = place.split(separator: "/").map(String.init)
            if relative.count >= shape.count,
               zip(shape, relative).allSatisfy({ PathPattern.match($0.0, $0.1) }) { return true }
        }
        // Application Support holds real settings and data: only the known
        // cache folders inside an app's folder, never the folder itself.
        if relative.starts(with: ["Library", "Application Support"]), relative.count >= 4 {
            return relative.dropFirst(3).contains { appCacheNames.contains($0) }
        }
        return false
    }
}
