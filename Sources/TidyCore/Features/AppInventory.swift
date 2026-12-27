import Foundation
#if canImport(CoreServices)
import CoreServices
#endif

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
