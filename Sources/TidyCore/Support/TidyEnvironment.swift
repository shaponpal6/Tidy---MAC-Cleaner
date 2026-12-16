import Foundation

/// Every real-world location TidyCore touches comes from here, so tests can
/// point the whole engine at a temporary fake home folder.
public struct TidyEnvironment: Sendable {
    /// The user's home folder (a fake one in tests).
    public let home: URL
    /// The user's private temp folder (DARWIN_USER_TEMP_DIR, the `$TMPDIR` that
    /// Metro, EAS and Photoshop write to).
    public let userTempDirectory: URL
    /// The user's private cache folder (DARWIN_USER_CACHE_DIR).
    public let userCacheDirectory: URL
    /// Folders that hold installed apps.
    public let applicationFolders: [URL]
    /// Folders that hold Apple's own apps (never uninstallable).
    public let systemApplicationFolders: [URL]
    /// The volume whose free space Tidy reports.
    public let volume: URL
    /// True only for the real Mac. Tests set false, which also turns off
    /// process and open-file inspection of the real machine.
    public let isLive: Bool

    public init(home: URL,
                userTempDirectory: URL,
                userCacheDirectory: URL,
                applicationFolders: [URL],
                systemApplicationFolders: [URL] = [],
                volume: URL,
                isLive: Bool) {
        self.home = home.standardizedFileURL
        self.userTempDirectory = userTempDirectory.standardizedFileURL
        self.userCacheDirectory = userCacheDirectory.standardizedFileURL
        self.applicationFolders = applicationFolders.map { $0.standardizedFileURL }
        self.systemApplicationFolders = systemApplicationFolders.map { $0.standardizedFileURL }
        self.volume = volume
        self.isLive = isLive
    }

    /// The real Mac.
    public static let live: TidyEnvironment = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return TidyEnvironment(
            home: home,
            userTempDirectory: darwinDirectory(_CS_DARWIN_USER_TEMP_DIR) ?? URL(fileURLWithPath: NSTemporaryDirectory()),
            userCacheDirectory: darwinDirectory(_CS_DARWIN_USER_CACHE_DIR) ?? home.appendingPathComponent("Library/Caches"),
            applicationFolders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
            systemApplicationFolders: [URL(fileURLWithPath: "/System/Applications")],
            volume: URL(fileURLWithPath: "/"),
            isLive: true)
    }()

    /// A fake environment rooted in `root` (used by tests and previews).
    public static func sandbox(root: URL) -> TidyEnvironment {
        let home = root.appendingPathComponent("home")
        return TidyEnvironment(
            home: home,
            userTempDirectory: root.appendingPathComponent("var/T"),
            userCacheDirectory: root.appendingPathComponent("var/C"),
            applicationFolders: [root.appendingPathComponent("Applications")],
            systemApplicationFolders: [],
            volume: root,
            isLive: false)
    }

    // MARK: Convenience paths

    /// `~/<relative>`
    public func homePath(_ relative: String) -> URL {
        relative.isEmpty ? home : home.appendingPathComponent(relative)
    }

    public var library: URL { homePath("Library") }

    /// `~/Library/Logs/Tidy` — holds history.json; Locked for every engine.
    public var logDirectory: URL { homePath("Library/Logs/Tidy") }
    public var historyFile: URL { logDirectory.appendingPathComponent("history.json") }

    /// `~/Library/Application Support/Tidy` — settings and free-space samples.
    public var supportDirectory: URL { homePath("Library/Application Support/Tidy") }

    /// The six personal folders the auto cleaner may never enter (safety rule 3).
    public var personalFolders: [URL] {
        ["Documents", "Desktop", "Downloads", "Movies", "Pictures", "Music"].map { homePath($0) }
    }

    private static func darwinDirectory(_ name: Int32) -> URL? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        let path = String(cString: buffer)
        return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
    }
}
