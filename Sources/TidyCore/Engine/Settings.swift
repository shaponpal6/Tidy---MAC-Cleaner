import Foundation

public enum GuideLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case english = "en"
    case bengali = "bn"
    public var id: String { rawValue }
    public var displayName: String { self == .english ? "English" : "বাংলা" }
}

/// User settings. Tidy never deletes anything on its own: every clean
/// starts from a button the user presses and a confirmation they accept.
public struct TidySettings: Codable, Sendable, Equatable {
    /// Bumped when a new version needs to adjust saved settings once.
    public static let currentVersion = 2
    public var settingsVersion: Int = TidySettings.currentVersion

    /// Categories included in Smart Scan.
    public var enabledCategories: Set<CategoryID> = Set(CategoryID.allCases)
    /// Paths Tidy never touches, in any engine.
    public var exclusions: [String] = []
    /// Practice mode: every clean only reports what it would remove.
    /// Off for new installs; a saved choice is kept.
    public var dryRun: Bool = false
    /// When on, even Safe items go to the Trash instead of being deleted
    /// permanently, so everything can be put back until the Trash is emptied.
    public var alwaysUseTrash: Bool = false

    // Reminders. They only post a notification; they never scan or delete.
    public var remindersEnabled: Bool = false
    public var reminderIntervalDays: Int = 7
    public var lowSpaceThresholdGB: Double = 30
    public var lastReminder: Date?

    public var notificationsEnabled: Bool = true
    public var soundEnabled: Bool = true
    public var guideLanguage: GuideLanguage = .english

    /// Cache folders the user picked for apps whose cache path could not be
    /// found (Premiere, After Effects, DaVinci...). Keyed by rule ID.
    public var customCacheFolders: [String: String] = [:]
    /// Extra folders where Tidy looks for idle projects (absolute paths).
    public var projectFolders: [String] = []

    /// A project counts as idle after this many days. 0 means any project.
    public var projectIdleDays: Int = 30
    public var appDataMinimumMB: Int = 100

    /// Monitoring. Alerts only post a notification.
    public var menuBarLiveStats: Bool = true
    public var alertsEnabled: Bool = true

    public var largeFileMinimumMB: Int = 100
    public var duplicateMinimumMB: Int = 1

    public init() {}

    public var exclusionURLs: [URL] { exclusions.map { URL(fileURLWithPath: $0) } }

    public var lowSpaceThresholdBytes: Int64 { ByteFormat.bytes(gigabytes: lowSpaceThresholdGB) }

    // Decode tolerantly, so new settings never wipe old ones. Keys of the old
    // automatic clean (autoCleanEnabled and friends) are ignored on purpose.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TidySettings()
        let version = (try? c.decode(Int.self, forKey: .settingsVersion)) ?? 1
        settingsVersion = TidySettings.currentVersion
        enabledCategories = (try? c.decode(Set<CategoryID>.self, forKey: .enabledCategories)) ?? d.enabledCategories
        if version < 2 { enabledCategories.formUnion(CategoryID.addedInV2) }
        exclusions = (try? c.decode([String].self, forKey: .exclusions)) ?? d.exclusions
        dryRun = (try? c.decode(Bool.self, forKey: .dryRun)) ?? d.dryRun
        alwaysUseTrash = (try? c.decode(Bool.self, forKey: .alwaysUseTrash)) ?? d.alwaysUseTrash
        remindersEnabled = (try? c.decode(Bool.self, forKey: .remindersEnabled)) ?? d.remindersEnabled
        reminderIntervalDays = (try? c.decode(Int.self, forKey: .reminderIntervalDays)) ?? d.reminderIntervalDays
        lowSpaceThresholdGB = (try? c.decode(Double.self, forKey: .lowSpaceThresholdGB)) ?? d.lowSpaceThresholdGB
        lastReminder = try? c.decode(Date.self, forKey: .lastReminder)
        notificationsEnabled = (try? c.decode(Bool.self, forKey: .notificationsEnabled)) ?? d.notificationsEnabled
        soundEnabled = (try? c.decode(Bool.self, forKey: .soundEnabled)) ?? d.soundEnabled
        guideLanguage = (try? c.decode(GuideLanguage.self, forKey: .guideLanguage)) ?? d.guideLanguage
        customCacheFolders = (try? c.decode([String: String].self, forKey: .customCacheFolders)) ?? d.customCacheFolders
        projectFolders = (try? c.decode([String].self, forKey: .projectFolders)) ?? d.projectFolders
        projectIdleDays = (try? c.decode(Int.self, forKey: .projectIdleDays)) ?? d.projectIdleDays
        appDataMinimumMB = (try? c.decode(Int.self, forKey: .appDataMinimumMB)) ?? d.appDataMinimumMB
        menuBarLiveStats = (try? c.decode(Bool.self, forKey: .menuBarLiveStats)) ?? d.menuBarLiveStats
        alertsEnabled = (try? c.decode(Bool.self, forKey: .alertsEnabled)) ?? d.alertsEnabled
        largeFileMinimumMB = (try? c.decode(Int.self, forKey: .largeFileMinimumMB)) ?? d.largeFileMinimumMB
        duplicateMinimumMB = (try? c.decode(Int.self, forKey: .duplicateMinimumMB)) ?? d.duplicateMinimumMB
    }

}

/// Reads and writes settings.json in ~/Library/Application Support/Tidy.
public struct SettingsStore: Sendable {
    public let file: URL

    public init(env: TidyEnvironment) {
        file = env.supportDirectory.appendingPathComponent("settings.json")
    }

    public func load() -> TidySettings {
        guard let data = try? Data(contentsOf: file),
              let settings = try? JSONDecoder.tidy.decode(TidySettings.self, from: data) else {
            return TidySettings()
        }
        return settings
    }

    public func save(_ settings: TidySettings) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.tidy.encode(settings) {
            try? data.write(to: file, options: .atomic)
        }
    }
}

/// Decides when to remind the user to scan. A reminder is only a
/// notification: it never scans and never deletes. Pure, so it is easy to test.
public enum ReminderPolicy {
    public enum Reason: String, Sendable, Equatable {
        case weekly
        case lowSpace
    }

    /// A low-space reminder waits at least this long before the next one.
    public static let lowSpaceCooldown: TimeInterval = 24 * 3600

    public static func decide(settings: TidySettings, now: Date, availableBytes: Int64?) -> Reason? {
        guard settings.remindersEnabled else { return nil }
        let sinceLast = settings.lastReminder.map { now.timeIntervalSince($0) } ?? .infinity
        if let availableBytes, availableBytes < settings.lowSpaceThresholdBytes, sinceLast >= lowSpaceCooldown {
            return .lowSpace
        }
        let interval = TimeInterval(max(1, settings.reminderIntervalDays)) * 86_400
        if sinceLast >= interval { return .weekly }
        return nil
    }
}
