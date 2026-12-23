import Foundation

/// A big folder an app keeps in ~/Library. Tidy has no rule for it, so it is
/// listed for the user to judge. Deleting it usually resets that app.
public struct AppDataEntry: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let location: String        // "Application Support", "Containers", ...
    public let bytes: Int64
    public let lastModified: Date?
    public let ownerName: String?      // installed app that owns it, if known
    public let isInstalled: Bool
    public let identity: FileIdentity?

    public var picked: PickedFile { PickedFile(url: url, title: name, bytes: bytes, identity: identity) }

    /// What the user should expect.
    public var advice: String {
        if !isInstalled { return "No installed app matches this name. Often a leftover, but check first.".tr }
        switch location {
        case "Caches", "Logs".tr: return "Rebuilt automatically by the app.".tr
        case "Developer": return "Developer tool data. Rebuilt when needed.".tr
        default: return "Settings, accounts or downloaded data. Deleting this can reset the app.".tr
        }
    }
}

/// Finds the largest app folders in ~/Library, including ones no rule knows.
public struct AppDataFinder: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    static let locations = ["Application Support", "Caches", "Containers", "Group Containers", "Logs",
                            "Developer", "Application Scripts", "WebKit", "HTTPStorages", "Android"]

    public func scan(minimumBytes: Int64, exclusions: [URL],
                     onProgress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [AppDataEntry] {
        let apps = await AppInventory(env: env).installedApps()
        var byID: [String: String] = [:]
        for app in apps { byID[app.bundleID.lowercased()] = app.name }
        let appNames = Set(apps.map { $0.name.lowercased() })
        let fm = FileManager.default
        let ledger = FileSizer.Ledger()
        var result: [AppDataEntry] = []
        for location in AppDataFinder.locations {
            let folder = env.homePath("Library/" + location)
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            for name in names.sorted() {
                try Task.checkCancellation()
                let lower = name.lowercased()
                if lower.hasPrefix(".") || lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") ||
                    lower == "apple" || lower == "tidy" || lower.hasPrefix("local.tidy") { continue }
                let url = folder.appendingPathComponent(name)
                if exclusions.contains(where: { url.isSameOrDescendant(of: $0) }) { continue }
                onProgress("Library/\(location)/\(name)")
                let m = FileSizer.measure(url, ledger: ledger)
                guard m.bytes >= minimumBytes else { continue }
                var owner: String?
                var installed = false
                let bare = lower.replacingOccurrences(of: "group.", with: "")
                for (id, appName) in byID where bare == id || bare.hasSuffix("." + id) || bare.hasPrefix(id + ".") {
                    owner = appName; installed = true; break
                }
                if owner == nil, appNames.contains(lower) { owner = name; installed = true }
                if owner == nil {
                    // A looser match: the folder name equals the app name, ignoring spaces.
                    let squeezed = lower.replacingOccurrences(of: " ", with: "")
                    if let match = appNames.first(where: { $0.replacingOccurrences(of: " ", with: "") == squeezed }) {
                        owner = match; installed = true
                    }
                }
                // A folder that looks like an app ID with no installed app, or
                // whose name clearly matches nothing, may belong to a removed
                // app. Plain names (Claude, Local) are shown as "unknown owner".
                let looksLikeBundleID = name.split(separator: ".").count >= 3
                let removed = owner == nil && looksLikeBundleID
                result.append(AppDataEntry(url: url, name: name, location: location, bytes: m.bytes,
                                           lastModified: m.newestModification, ownerName: owner,
                                           isInstalled: !removed, identity: FileIdentity.of(url)))
            }
        }
        return result.sorted { $0.bytes > $1.bytes }
    }
}
