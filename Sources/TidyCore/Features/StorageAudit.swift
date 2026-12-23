import Foundation

/// Who an item in ~/Library (or a hidden folder in your home) belongs to.
public enum AuditStatus: String, Sendable, CaseIterable, Identifiable, Hashable {
    case installed
    case leftover
    case apple
    case developer
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .installed: "Installed app".tr
        case .leftover: "Removed app".tr
        case .apple: "macOS / Apple".tr
        case .developer: "Developer tool".tr
        case .other: "Other".tr
        }
    }

    public var symbol: String {
        switch self {
        case .installed: "app.badge.checkmark"
        case .leftover: "shippingbox"
        case .apple: "apple.logo"
        case .developer: "hammer"
        case .other: "questionmark.folder"
        }
    }
}

/// One folder or file in the audit, with its size and owner.
public struct AuditEntry: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    /// Where it lives, for example "Application Support" or "Home (hidden)".
    public let location: String
    /// The app or tool it belongs to, as well as Tidy can tell.
    public let owner: String
    public let bundleID: String?
    public let status: AuditStatus
    public let bytes: Int64
    public let modified: Date?

    public init(url: URL, location: String, owner: String, bundleID: String?, status: AuditStatus,
                bytes: Int64, modified: Date?) {
        self.url = url
        self.location = location
        self.owner = owner
        self.bundleID = bundleID
        self.status = status
        self.bytes = bytes
        self.modified = modified
    }
}

/// A read-only audit of where space goes in ~/Library and in the hidden
/// folders of your home. It measures and labels; it never deletes anything.
public struct StorageAudit: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    /// ~/Library folders audited one level deep, with display names.
    static let libraryFolders: [(String, String)] = [
        ("Library/Application Support", "Application Support"),
        ("Library/Caches", "Caches"),
        ("Library/Containers", "Containers"),
        ("Library/Group Containers", "Group Containers"),
        ("Library/Logs", "Logs"),
        ("Library/Developer", "Developer"),
        ("Library/Saved Application State", "Saved State"),
        ("Library/HTTPStorages", "Web Storage"),
        ("Library/WebKit", "WebKit Data"),
        ("Library/Preferences", "Preferences"),
        ("Library/Mail", "Mail"),
        ("Library/Messages", "Messages"),
        ("Library/Android", "Android")
    ]

    /// Hidden home folders that belong to developer tools.
    static let developerDotFolders: Set<String> = [
        ".npm", ".gradle", ".android", ".cache", ".cargo", ".rustup", ".m2", ".composer", ".wp-cli",
        ".pub-cache", ".bun", ".deno", ".nvm", ".pyenv", ".rbenv", ".gem", ".conda", ".ollama", ".lmstudio",
        ".expo", ".yarn", ".pnpm-store", ".node-gyp", ".docker", ".vscode", ".cursor", ".swiftpm", ".dartServer",
        ".local", ".config", ".kube", ".minikube", ".colima", ".orbstack", ".terraform.d", ".sdkman"
    ]

    /// Entries smaller than this are left out to keep the list readable.
    public static let minimumBytes: Int64 = 1_000_000

    public func run(progress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [AuditEntry] {
        let inventory = AppInventory(env: env)
        let installedIDs = inventory.installedBundleIDs()
        let installedNames = installedAppNames()
        let ledger = FileSizer.Ledger()
        let fm = FileManager.default
        var result: [AuditEntry] = []

        func add(_ url: URL, location: String) {
            if FileSizer.isCloudOnly(url) { return }
            let measured = FileSizer.measure(url, ledger: ledger)
            guard measured.bytes >= StorageAudit.minimumBytes else { return }
            let (owner, id, status) = classify(url.lastPathComponent, location: location,
                                               installedIDs: installedIDs, installedNames: installedNames)
            result.append(AuditEntry(url: url, location: location, owner: owner, bundleID: id, status: status,
                                     bytes: measured.bytes, modified: measured.newestModification))
        }

        for (relative, location) in StorageAudit.libraryFolders {
            let folder = env.homePath(relative)
            guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { continue }
            progress("~/" + relative)
            for name in names.sorted() where !name.hasPrefix(".") {
                try Task.checkCancellation()
                add(folder.appendingPathComponent(name), location: location)
            }
        }

        if let names = try? fm.contentsOfDirectory(atPath: env.home.path) {
            progress("~ (hidden folders)")
            for name in names.sorted() where name.hasPrefix(".") && name != ".Trash" && name != ".DS_Store" {
                try Task.checkCancellation()
                let url = env.home.appendingPathComponent(name)
                guard PathPattern.isRealDirectory(url) else { continue }
                add(url, location: "Home (hidden)")
            }
            let trash = env.homePath(".Trash")
            if fm.fileExists(atPath: trash.path) { add(trash, location: "Trash") }
        }
        return result.sorted { $0.bytes > $1.bytes }
    }

    func installedAppNames() -> Set<String> {
        var names = Set<String>()
        let inventory = AppInventory(env: env)
        for folder in env.applicationFolders + env.systemApplicationFolders {
            for url in inventory.appBundles(in: folder) {
                names.insert(url.deletingPathExtension().lastPathComponent.lowercased())
            }
        }
        return names
    }

    /// Owner name, bundle ID (when the name is one) and status for an entry.
    func classify(_ name: String, location: String, installedIDs: Set<String>,
                  installedNames: Set<String>) -> (String, String?, AuditStatus) {
        if location == "Trash" { return ("Trash", nil, .other) }
        if location == "Home (hidden)" || location == "Developer" || location == "Android" {
            return (name, nil, .developer)
        }
        if location == "Mail" || location == "Messages" { return (location, nil, .apple) }

        var base = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let lower = base.lowercased()
        if lower.hasPrefix("com.apple.") || lower.hasPrefix("group.com.apple.") || lower.contains(".com.apple.")
            || ["cloudkit", "geoservices", "familycircle", "callhistorydb", "knowledge", "metadata",
                "mobilesync", "addressbook", "accounts", "icdd", "syncservices"].contains(lower) {
            return (base, nil, .apple)
        }
        if AppInventory.looksLikeBundleID(base) {
            let friendly = LeftoversRule.friendlyName(lower)
            if AppInventory.isKnown(lower, in: installedIDs) { return (friendly, base, .installed) }
            if env.isLive && AppInventory.launchServicesKnows(lower) { return (friendly, base, .installed) }
            return (friendly, base, .leftover)
        }
        // Group containers: "ABCDE12345.com.example.app" or "group.com.example".
        if installedIDs.contains(where: { $0.count >= 5 && lower.contains($0) }) { return (base, nil, .installed) }
        if installedNames.contains(lower) { return (base, nil, .installed) }
        let devNames: Set<String> = ["homebrew", "pip", "yarn", "pnpm", "cocoapods", "org.swift.swiftpm", "jetbrains",
                                     "go-build", "node-gyp", "ms-playwright", "cypress", "deno", "composer", "code",
                                     "cursor", "simulator", "xcode", "android", "google"]
        if devNames.contains(lower) { return (base, nil, .developer) }
        return (base, nil, .other)
    }
}
