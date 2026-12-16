import Foundation

public enum GuideLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case english = "en"
    case bengali = "bn"
    public var id: String { rawValue }
    public var displayName: String { self == .english ? "English" : "বাংলা" }
}

/// User settings, shared by the app and the scheduled run.
public struct TidySettings: Codable, Sendable, Equatable {
    /// Categories included in Smart Scan and the scheduled run.
    public var enabledCategories: Set<CategoryID> = Set(CategoryID.allCases)
    /// Paths Tidy never touches, in any engine.
    public var exclusions: [String] = []
    /// When on, every clean only reports what it would remove. On by default
    /// so the first runs are dry runs (Stage 1: "dry run only at first").
    public var dryRun: Bool = true

    // Auto clean (approved: once a week, or when free space drops below 30 GB).
    public var autoCleanEnabled: Bool = true
    public var autoCleanIntervalDays: Int = 7
    public var lowSpaceThresholdGB: Double = 30
    public var lastAutoClean: Date?

    public var notificationsEnabled: Bool = true
    public var soundEnabled: Bool = true
    public var guideLanguage: GuideLanguage = .english

    /// Cache folders the user picked for apps whose cache path could not be
    /// found (Premiere, After Effects, DaVinci...). Keyed by rule ID.
    public var customCacheFolders: [String: String] = [:]

    public var largeFileMinimumMB: Int = 100
    public var duplicateMinimumMB: Int = 1

    public init() {}

    public var exclusionURLs: [URL] { exclusions.map { URL(fileURLWithPath: $0) } }

    public var lowSpaceThresholdBytes: Int64 { ByteFormat.bytes(gigabytes: lowSpaceThresholdGB) }

    // Decode tolerantly, so new settings never wipe old ones.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TidySettings()
        enabledCategories = (try? c.decode(Set<CategoryID>.self, forKey: .enabledCategories)) ?? d.enabledCategories
        exclusions = (try? c.decode([String].self, forKey: .exclusions)) ?? d.exclusions
        dryRun = (try? c.decode(Bool.self, forKey: .dryRun)) ?? d.dryRun
        autoCleanEnabled = (try? c.decode(Bool.self, forKey: .autoCleanEnabled)) ?? d.autoCleanEnabled
        autoCleanIntervalDays = (try? c.decode(Int.self, forKey: .autoCleanIntervalDays)) ?? d.autoCleanIntervalDays
        lowSpaceThresholdGB = (try? c.decode(Double.self, forKey: .lowSpaceThresholdGB)) ?? d.lowSpaceThresholdGB
        lastAutoClean = try? c.decode(Date.self, forKey: .lastAutoClean)
        notificationsEnabled = (try? c.decode(Bool.self, forKey: .notificationsEnabled)) ?? d.notificationsEnabled
        soundEnabled = (try? c.decode(Bool.self, forKey: .soundEnabled)) ?? d.soundEnabled
        guideLanguage = (try? c.decode(GuideLanguage.self, forKey: .guideLanguage)) ?? d.guideLanguage
        customCacheFolders = (try? c.decode([String: String].self, forKey: .customCacheFolders)) ?? d.customCacheFolders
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

/// Decides when the scheduled clean runs. Pure, so it is easy to test.
public enum AutoCleanPolicy {
    public enum Trigger: String, Sendable, Equatable {
        case weekly
        case lowSpace
    }

    /// The low-space trigger waits at least this long between runs, so a disk
    /// that stays below the threshold is not cleaned over and over.
    public static let lowSpaceCooldown: TimeInterval = 6 * 3600

    public static func decide(settings: TidySettings, now: Date, availableBytes: Int64?) -> Trigger? {
        guard settings.autoCleanEnabled else { return nil }
        let sinceLast = settings.lastAutoClean.map { now.timeIntervalSince($0) } ?? .infinity
        if let availableBytes, availableBytes < settings.lowSpaceThresholdBytes, sinceLast >= lowSpaceCooldown {
            return .lowSpace
        }
        let interval = TimeInterval(max(1, settings.autoCleanIntervalDays)) * 86_400
        if sinceLast >= interval { return .weekly }
        return nil
    }
}
