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
        ".m2/repository",
        // Throwaway copies of headless (automated) browser runs.
        "Library/Application Support/Google/Chrome-headless/scoped_dir*",
        ".expo/schema-cache", ".expo/native-modules-cache", ".wp-cli/cache/*"
    ]

    /// The same, relative to macOS's per-user cache and temp folders.
    static let cacheDirectoryPlaces = ["clang/ModuleCache", "com.google.Chrome.helper/com.apple.metal"]
    static let temporaryPlaces = ["node-compile-cache"]

    /// The part of `target` below `base`, or nil when it is not inside it.
    private static func below(_ base: URL, _ target: [String]) -> [String]? {
        let parts = (PathValidator.realPath(base) ?? base).pathComponents
        guard target.count > parts.count, Array(target.prefix(parts.count)) == parts else { return nil }
        return Array(target.dropFirst(parts.count))
    }

    private static func isAt(_ relative: [String], oneOf places: [String]) -> Bool {
        places.contains { place in
            let shape = place.split(separator: "/").map(String.init)
            return relative.count >= shape.count && zip(shape, relative).allSatisfy { PathPattern.match($0.0, $0.1) }
        }
    }

    public static func permits(_ url: URL, env: TidyEnvironment) -> Bool {
        let target = (PathValidator.realPath(url) ?? url).pathComponents
        if let relative = below(env.userCacheDirectory, target) { return isAt(relative, oneOf: cacheDirectoryPlaces) }
        if let relative = below(env.userTempDirectory, target) { return isAt(relative, oneOf: temporaryPlaces) }
        guard let relative = below(env.home, target) else { return false }
        // Tidy's own record of what it removed is never removed.
        if relative.starts(with: ["Library", "Logs", "Tidy"]) { return false }

        if isAt(relative, oneOf: places) { return true }
        // Application Support holds real settings and data: only the known
        // cache folders inside an app's folder, never the folder itself.
        if relative.starts(with: ["Library", "Application Support"]), relative.count >= 4 {
            return relative.dropFirst(3).contains { appCacheNames.contains($0) }
        }
        return false
    }
}
