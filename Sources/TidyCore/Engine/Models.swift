import Foundation

/// The four tiers from the master plan. Every item is in exactly one.
public enum Tier: String, Codable, Sendable, CaseIterable, Comparable {
    /// Pre-ticked in Smart Scan and deleted permanently, but only after the
    /// user confirms. Tidy never cleans anything on its own.
    case safe
    /// Cleaned only when ticked, moved to the Trash.
    case review
    /// Instructions only. Tidy never deletes it.
    case guide
    /// Never touched, never offered.
    case locked

    private var order: Int {
        switch self { case .safe: 0; case .review: 1; case .guide: 2; case .locked: 3 }
    }
    public static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.order < rhs.order }

    public var displayName: String {
        switch self {
        case .safe: "Safe"
        case .review: "Review"
        case .guide: "Guide"
        case .locked: "Locked"
        }
    }

    /// How an item of this tier is removed (approved decision: Safe is
    /// permanent, everything else goes to the Trash).
    public var deletionMode: DeletionMode {
        switch self {
        case .safe: .permanent
        case .review: .trash
        case .guide, .locked: .never
        }
    }
}

public enum DeletionMode: String, Codable, Sendable {
    case permanent
    case trash
    case never
}

/// Junk categories. Each can be turned on or off in Settings.
public enum CategoryID: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case general
    case appCaches
    case browsersChat
    case xcodeIOS
    case iosDevices
    case androidJS
    case devTools
    case projects
    case videoEditing
    case photoAudio
    case mail
    case leftovers

    public var id: String { rawValue }

    /// Categories added in Tidy 0.2. Turned on for people who already had
    /// settings saved, so an upgrade scans them too.
    public static let addedInV2: Set<CategoryID> = [.appCaches, .iosDevices, .projects, .mail, .leftovers]

    public var displayName: String {
        switch self {
        case .general: "System Junk"
        case .appCaches: "App Caches"
        case .browsersChat: "Browsers & Chat"
        case .xcodeIOS: "Xcode"
        case .iosDevices: "iPhone & iPad"
        case .androidJS: "Android & JS"
        case .devTools: "Other Dev Tools"
        case .projects: "Project Build Files"
        case .videoEditing: "Video Editing"
        case .photoAudio: "Photo & Audio"
        case .mail: "Mail"
        case .leftovers: "Leftovers of Removed Apps"
        }
    }

    /// One plain sentence shown under the category name.
    public var summary: String {
        switch self {
        case .general: "Logs, crash reports, temporary files, old installers and the Trash."
        case .appCaches: "Caches that apps keep in ~/Library, in app containers and in Electron apps."
        case .browsersChat: "Browser and chat app caches. Logins, cookies and history are never touched."
        case .xcodeIOS: "DerivedData, device support files, simulators and archives."
        case .iosDevices: "iPhone and iPad backups and downloaded software updates."
        case .androidJS: "Gradle, npm, Yarn, pnpm, Expo and Android SDK files."
        case .devTools: "Homebrew, pip, Composer, Cargo, Maven, JetBrains, VS Code and more."
        case .projects: "node_modules, vendor, build and similar folders in projects idle for 30 days."
        case .videoEditing: "Media caches of Premiere, After Effects, CapCut, DaVinci and Final Cut."
        case .photoAudio: "Photoshop temp files and Lightroom previews."
        case .mail: "Attachments Mail saved when you opened them."
        case .leftovers: "Files left behind by apps you already deleted."
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .general: "tray.full"
        case .appCaches: "square.stack.3d.up"
        case .browsersChat: "safari"
        case .xcodeIOS: "hammer"
        case .iosDevices: "iphone"
        case .androidJS: "curlybraces"
        case .devTools: "wrench.and.screwdriver"
        case .projects: "folder.badge.gearshape"
        case .videoEditing: "film"
        case .photoAudio: "photo.on.rectangle"
        case .mail: "envelope"
        case .leftovers: "shippingbox"
        }
    }
}

/// Whether something comes back after it is removed.
public enum Recreation: String, Codable, Sendable {
    case automatically   // the app rebuilds it on its own
    case onNextUse       // rebuilt or re-downloaded the next time you use the feature
    case never           // gone for good

    public var displayText: String {
        switch self {
        case .automatically: "Recreated automatically"
        case .onNextUse: "Recreated or re-downloaded when needed"
        case .never: "Not recreated"
        }
    }
}

/// "What it is, what happens if it is deleted, and whether it will be recreated."
public struct Explanation: Codable, Sendable, Hashable {
    public var what: String
    public var ifDeleted: String
    public var recreation: Recreation

    public init(what: String, ifDeleted: String, recreation: Recreation) {
        self.what = what
        self.ifDeleted = ifDeleted
        self.recreation = recreation
    }
}

/// A file-system identity captured at scan time. If the path is replaced
/// afterwards (different inode), the delete is refused (safety rule 5).
public struct FileIdentity: Codable, Sendable, Hashable {
    public let device: Int64
    public let inode: UInt64

    public init(device: Int64, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    public static func of(_ url: URL) -> FileIdentity? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return FileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }
}

/// One cleanable thing found by a rule.
public struct JunkItem: Identifiable, Codable, Sendable, Hashable {
    public let id: UUID
    public let url: URL
    public let ruleID: String
    public let category: CategoryID
    public let tier: Tier
    public let title: String
    public let subtitle: String
    public let allocatedSize: Int64
    public let fileCount: Int
    public let newestModification: Date?
    public let explanation: Explanation
    public let identity: FileIdentity?
    /// How this item is removed. Normally follows the tier; emptying the
    /// Trash is the one Review item removed permanently.
    public let mode: DeletionMode
    /// Set when the item is shown but cannot be cleaned right now
    /// (running app, open file, too new). Shown only, never deleted.
    public let blockedReason: String?
    /// When the block is a running app, a name pattern for that app, so the
    /// user can choose to quit it and scan again. Never quit automatically.
    public let blockedOwner: String?

    public init(id: UUID = UUID(), url: URL, ruleID: String, category: CategoryID, tier: Tier,
                title: String, subtitle: String, allocatedSize: Int64, fileCount: Int,
                newestModification: Date?, explanation: Explanation, identity: FileIdentity?,
                mode: DeletionMode? = nil, blockedReason: String?, blockedOwner: String? = nil) {
        self.id = id
        self.url = url
        self.ruleID = ruleID
        self.category = category
        self.tier = tier
        self.title = title
        self.subtitle = subtitle
        self.allocatedSize = allocatedSize
        self.fileCount = fileCount
        self.newestModification = newestModification
        self.explanation = explanation
        self.identity = identity
        self.mode = mode ?? tier.deletionMode
        self.blockedReason = blockedReason
        self.blockedOwner = blockedReason == nil ? nil : blockedOwner
    }

    public var deletionMode: DeletionMode {
        guard blockedReason == nil, tier == .safe || tier == .review else { return .never }
        return mode
    }

    public var isCleanable: Bool { deletionMode != .never }
}

/// A rule could not find an app's cache folder (it may have been moved in
/// the app's settings), so the user is asked to choose it.
public struct FolderRequest: Codable, Sendable, Hashable, Identifiable {
    public var id: String { ruleID }
    public let ruleID: String
    public let appName: String
    public let hint: String
}

/// Everything one Smart Scan found.
public struct ScanReport: Sendable, Codable {
    public var items: [JunkItem]
    public var folderRequests: [FolderRequest]
    public var unreadableLocations: [String]
    public var startedAt: Date
    public var finishedAt: Date

    public init(items: [JunkItem], folderRequests: [FolderRequest], unreadableLocations: [String],
                startedAt: Date, finishedAt: Date) {
        self.items = items
        self.folderRequests = folderRequests
        self.unreadableLocations = unreadableLocations
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    public func items(in category: CategoryID) -> [JunkItem] {
        items.filter { $0.category == category }
    }

    public func total(tier: Tier, cleanableOnly: Bool = true) -> Int64 {
        items.filter { $0.tier == tier && (!cleanableOnly || $0.isCleanable) }
            .reduce(0) { $0 + $1.allocatedSize }
    }

    /// "How many GB can be freed safely" on the Dashboard.
    public var safelyFreeable: Int64 { total(tier: .safe) }

    /// Space held by items that are blocked right now (mostly by running apps).
    public var blockedBytes: Int64 {
        items.filter { $0.blockedReason != nil && ($0.tier == .safe || $0.tier == .review) }
            .reduce(0) { $0 + $1.allocatedSize }
    }

    /// Running-app patterns that block at least one item, with the space
    /// they hold, largest first.
    public var blockingOwners: [(owner: String, bytes: Int64)] {
        var totals: [String: Int64] = [:]
        for item in items {
            if let owner = item.blockedOwner { totals[owner, default: 0] += item.allocatedSize }
        }
        return totals.map { (owner: $0.key, bytes: $0.value) }.sorted { $0.bytes > $1.bytes }
    }
}
