import Foundation

public struct InstalledApp: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let bundleID: String
    public let version: String
    public let bytes: Int64
    public let isApple: Bool
    public let isAppStore: Bool
    public let lastUsed: Date?

    /// Apple's own apps are part of macOS and cannot be removed here.
    public var canUninstall: Bool { !isApple }
}

/// A file that belongs to an app: caches, support files, preferences...
public struct AppFile: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let kind: String       // "Caches", "Preferences", ...
    public let bytes: Int64
    public let identity: FileIdentity?

    public var picked: PickedFile { PickedFile(url: url, bytes: bytes, identity: identity) }
}

/// Support files left behind by an app that is no longer installed.
public struct Leftover: Identifiable, Sendable, Hashable {
    public var id: String { bundleID }
    public let bundleID: String
    public let files: [AppFile]
    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

/// A launch agent or daemon that starts at login.
public struct LoginItemInfo: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let label: String
    public let path: String
    public let program: String?
    public let scope: String      // "You", "All users", "System service"
    public let runsAtLoad: Bool
}

public struct AppInventory: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    /// ~/Library folders searched for an app's own files, with display names.
    static let supportLocations: [(String, String)] = [
        ("Library/Application Support", "Application Support"),
        ("Library/Caches", "Caches"),
        ("Library/Preferences", "Preferences"),
        ("Library/Containers", "Container"),
        ("Library/Group Containers", "Group Container"),
        ("Library/Saved Application State", "Saved State"),
        ("Library/Logs", "Logs"),
        ("Library/HTTPStorages", "Web Storage"),
        ("Library/WebKit", "WebKit Data"),
        ("Library/LaunchAgents", "Launch Agent"),
        ("Library/Cookies", "Cookies"),
        ("Library/Application Scripts", "Scripts")
    ]

    // MARK: Installed apps

    public func installedApps() async -> [InstalledApp] {
        var apps: [InstalledApp] = []
        var seen = Set<String>()
        for folder in env.applicationFolders {
            for url in appBundles(in: folder) where !seen.contains(url.path) {
                seen.insert(url.path)
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
                let info = bundle.infoDictionary ?? [:]
                let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let version = (info["CFBundleShortVersionString"] as? String) ?? ""
                let size = FileSizer.measure(url).bytes
                let used = try? url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate
                apps.append(InstalledApp(
                    url: url, name: name, bundleID: id, version: version, bytes: size,
                    isApple: id.lowercased().hasPrefix("com.apple."),
                    isAppStore: FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path),
                    lastUsed: used))
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// .app bundles at the top of a folder, and one level down (vendor folders
    /// such as "Adobe Photoshop 2025" or "Utilities").
    func appBundles(in folder: URL) -> [URL] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return [] }
        var result: [URL] = []
        for name in names where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            if url.pathExtension == "app" { result.append(url); continue }
            if PathPattern.isRealDirectory(url), let inner = try? fm.contentsOfDirectory(atPath: url.path) {
                result += inner.filter { $0.hasSuffix(".app") }.map { url.appendingPathComponent($0) }
            }
        }
        return result
    }

    // MARK: Related files

    public func relatedFiles(for app: InstalledApp) -> [AppFile] {
        relatedFiles(bundleID: app.bundleID, appName: app.name)
    }

    public func relatedFiles(bundleID: String, appName: String?) -> [AppFile] {
        let fm = FileManager.default
        let id = bundleID.lowercased()
        let name = appName?.lowercased()
        var files: [AppFile] = []
        for (relative, kind) in AppInventory.supportLocations {
            let folder = env.homePath(relative)
            guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            for entry in entries {
                let lower = entry.lowercased()
                let byID = lower == id || lower.hasPrefix(id + ".") || lower == id + ".plist" ||
                    lower.hasSuffix("." + id) || lower == id + ".savedstate" || lower == id + ".binarycookies" ||
                    (relative == "Library/Group Containers" && lower.hasSuffix(id))
                let byName = name.map { $0.count >= 3 && lower == $0 } ?? false
                guard byID || byName else { continue }
                let url = folder.appendingPathComponent(entry)
                if FileSizer.isCloudOnly(url) { continue }
                let size = FileSizer.measure(url).bytes
                files.append(AppFile(url: url, kind: kind, bytes: size, identity: FileIdentity.of(url)))
            }
        }
        return files.sorted { $0.bytes > $1.bytes }
    }

    // MARK: Leftovers

    /// Support folders named after a bundle ID that no installed app has.
    /// Apple's own IDs are never listed.
    public func leftovers(installed: [InstalledApp]) -> [Leftover] {
        var known = Set(installed.map { $0.bundleID.lowercased() })
        for folder in env.systemApplicationFolders {
            for url in appBundles(in: folder) {
                if let id = Bundle(url: url)?.bundleIdentifier { known.insert(id.lowercased()) }
            }
        }
        let fm = FileManager.default
        var found: [String: [AppFile]] = [:]
        let locations = AppInventory.supportLocations.filter {
            ["Library/Application Support", "Library/Caches", "Library/Containers", "Library/Preferences",
             "Library/Saved Application State", "Library/HTTPStorages", "Library/WebKit"].contains($0.0)
        }
        for (relative, kind) in locations {
            let folder = env.homePath(relative)
            guard let entries = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            for entry in entries {
                var id = entry
                for suffix in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(suffix) {
                    id = String(id.dropLast(suffix.count))
                }
                guard AppInventory.looksLikeBundleID(id) else { continue }
                let lower = id.lowercased()
                if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") { continue }
                if known.contains(lower) || known.contains(where: { lower.hasPrefix($0 + ".") || $0.hasPrefix(lower + ".") }) {
                    continue
                }
                if ["local.tidy", "com.spxcircle.tidy"].contains(where: { lower.hasPrefix($0) }) { continue }
                let url = folder.appendingPathComponent(entry)
                let size = FileSizer.measure(url).bytes
                guard size > 0 else { continue }
                found[lower, default: []].append(AppFile(url: url, kind: kind, bytes: size, identity: FileIdentity.of(url)))
            }
        }
        return found.map { Leftover(bundleID: $0.key, files: $0.value) }.sorted { $0.bytes > $1.bytes }
    }

    static func looksLikeBundleID(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        guard parts.count >= 3, let first = parts.first else { return false }
        let tlds: Set<String> = ["com", "org", "net", "io", "app", "co", "dev", "me", "de", "us", "uk", "jp", "cn", "ru", "fr", "ai"]
        return tlds.contains(first.lowercased()) && !name.contains(" ")
    }

    // MARK: Login items

    /// Launch agents and daemons. macOS gives apps no API to list every
    /// login item; the full list is in System Settings → General → Login Items.
    public func loginItems() -> [LoginItemInfo] {
        let places: [(URL, String)] = [
            (env.homePath("Library/LaunchAgents"), "You"),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), "All users"),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), "System service")
        ]
        var items: [LoginItemInfo] = []
        for (folder, scope) in places {
            if !env.isLive && scope != "You" { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names where name.hasSuffix(".plist") {
                let url = folder.appendingPathComponent(name)
                let dict = (try? Data(contentsOf: url)).flatMap {
                    try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
                } ?? [:]
                let label = dict["Label"] as? String ?? String(name.dropLast(6))
                let program = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first
                items.append(LoginItemInfo(label: label, path: url.path, program: program, scope: scope,
                                           runsAtLoad: dict["RunAtLoad"] as? Bool ?? false))
            }
        }
        return items.sorted { $0.label < $1.label }
    }

    public static let loginItemsSettingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
}
