import Foundation

// MARK: - Growth tracker

/// One measurement of a folder on one day.
public struct FolderSize: Codable, Sendable, Hashable {
    public let path: String
    public let bytes: Int64
    public init(path: String, bytes: Int64) { self.path = path; self.bytes = bytes }
}

public struct GrowthSnapshot: Codable, Sendable, Identifiable, Hashable {
    public var id: Date { date }
    public let date: Date
    public let folders: [FolderSize]
    public init(date: Date, folders: [FolderSize]) { self.date = date; self.folders = folders }
}

public struct GrowthChange: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let path: String
    public let before: Int64
    public let now: Int64
    public var delta: Int64 { now - before }
}

/// Measures the folders that usually grow (the top level of the home folder
/// and of ~/Library) and keeps up to 30 snapshots, so Tidy can say what grew.
/// Read only: it measures, it never changes anything.
public actor GrowthTracker {
    private let file: URL
    private var snapshots: [GrowthSnapshot] = []
    private var loaded = false

    public init(env: TidyEnvironment) {
        file = env.supportDirectory.appendingPathComponent("growth.json")
    }

    public func all() -> [GrowthSnapshot] { loadIfNeeded(); return snapshots }

    /// Folders worth tracking. Hidden ones are included: .gradle, .npm, .cache
    /// are classic growers.
    public static func trackedFolders(env: TidyEnvironment) -> [URL] {
        let fm = FileManager.default
        var result: [URL] = []
        let skip: Set<String> = [".Trash", "Library", ".DS_Store"]
        for base in [env.home, env.library] {
            guard let names = try? fm.contentsOfDirectory(atPath: base.path) else { continue }
            for name in names.sorted() where !skip.contains(name) {
                let url = base.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { continue }
                result.append(url)
            }
        }
        return result
    }

    /// Takes a new snapshot. Slow on big disks: call it off the main thread.
    public func takeSnapshot(env: TidyEnvironment, now: Date = Date(), progress: (@Sendable (Int, Int) -> Void)? = nil) -> GrowthSnapshot {
        loadIfNeeded()
        let folders = GrowthTracker.trackedFolders(env: env)
        var sizes: [FolderSize] = []
        let ledger = FileSizer.Ledger()
        for (i, url) in folders.enumerated() {
            if Task.isCancelled { break }
            let m = FileSizer.measure(url, ledger: ledger)
            if m.bytes > 50 * 1024 * 1024 { sizes.append(FolderSize(path: url.path, bytes: m.bytes)) }
            progress?(i + 1, folders.count)
        }
        let snap = GrowthSnapshot(date: now, folders: sizes)
        // Measurements taken within a few minutes replace each other; later
        // ones are kept, so a comparison works on the very same day.
        snapshots.removeAll { abs($0.date.timeIntervalSince(now)) < 600 }
        snapshots.append(snap)
        snapshots.sort { $0.date < $1.date }
        if snapshots.count > 60 { snapshots.removeFirst(snapshots.count - 60) }
        save()
        return snap
    }

    /// Biggest growers between the oldest snapshot at least `minDays` old
    /// (or the oldest one) and the latest. Pure given the snapshots.
    public static func changes(in snapshots: [GrowthSnapshot], minimumBytes: Int64 = 100 * 1024 * 1024,
                               sinceLast: Bool = false) -> (from: Date, to: Date, items: [GrowthChange])? {
        guard snapshots.count >= 2, let latest = snapshots.last else { return nil }
        let first = sinceLast ? snapshots[snapshots.count - 2] : snapshots[0]
        guard first.date < latest.date else { return nil }
        let old = Dictionary(first.folders.map { ($0.path, $0.bytes) }, uniquingKeysWith: { a, _ in a })
        var items: [GrowthChange] = []
        for f in latest.folders {
            let before = old[f.path] ?? 0
            if abs(f.bytes - before) >= minimumBytes { items.append(GrowthChange(path: f.path, before: before, now: f.bytes)) }
        }
        for (path, before) in old where !latest.folders.contains(where: { $0.path == path }) && before >= minimumBytes {
            items.append(GrowthChange(path: path, before: before, now: 0))
        }
        return (first.date, latest.date, items.sorted { abs($0.delta) > abs($1.delta) })
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder.tidy.decode([GrowthSnapshot].self, from: data) { snapshots = s }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.tidy.encode(snapshots) { try? data.write(to: file, options: .atomic) }
    }
}

// MARK: - Alerts (notification only)

/// What an alert can be about. Alerts only post a notification: they never
/// scan, quit apps or delete anything.
public enum MonitorAlert: String, Sendable, Equatable, CaseIterable {
    case memoryPressure, diskDrop, hotMac, longUptime

    public var title: String {
        switch self {
        case .memoryPressure: "Memory is under pressure".tr
        case .diskDrop: "Free space is dropping fast".tr
        case .hotMac: "Your Mac is running hot".tr
        case .longUptime: "Time for a restart".tr
        }
    }
}

public struct AlertInput: Sendable {
    public var memoryPressureLevel: Int
    public var consecutiveHighPressureChecks: Int
    public var thermalSerious: Bool
    public var uptime: TimeInterval
    /// Free bytes now and about 24 hours ago (nil when unknown).
    public var availableNow: Int64?
    public var available24hAgo: Int64?
    public init(memoryPressureLevel: Int, consecutiveHighPressureChecks: Int, thermalSerious: Bool, uptime: TimeInterval,
                availableNow: Int64?, available24hAgo: Int64?) {
        self.memoryPressureLevel = memoryPressureLevel; self.consecutiveHighPressureChecks = consecutiveHighPressureChecks
        self.thermalSerious = thermalSerious; self.uptime = uptime
        self.availableNow = availableNow; self.available24hAgo = available24hAgo
    }
}

public enum AlertPolicy {
    /// Minimum time before the same alert may appear again.
    public static let cooldown: TimeInterval = 12 * 3600
    public static let dropThresholdBytes: Int64 = 5 * 1024 * 1024 * 1024
    public static let uptimeLimit: TimeInterval = 21 * 86_400
    /// Memory pressure must stay high for this many checks (about 10 minutes).
    public static let pressureChecks = 5

    /// Alerts that apply now, minus those still cooling down. Pure.
    public static func decide(_ input: AlertInput, lastShown: [MonitorAlert: Date], now: Date) -> [MonitorAlert] {
        var due: [MonitorAlert] = []
        if input.memoryPressureLevel >= 2, input.consecutiveHighPressureChecks >= pressureChecks { due.append(.memoryPressure) }
        if let a = input.availableNow, let b = input.available24hAgo, b - a >= dropThresholdBytes { due.append(.diskDrop) }
        if input.thermalSerious { due.append(.hotMac) }
        if input.uptime >= uptimeLimit { due.append(.longUptime) }
        return due.filter { now.timeIntervalSince(lastShown[$0] ?? .distantPast) >= cooldown }
    }

    public static func body(for alert: MonitorAlert, input: AlertInput) -> String {
        switch alert {
        case .memoryPressure: return "Memory has been under pressure for a while. Open Tidy → Performance to see which apps use the most."
        case .diskDrop:
            let drop = (input.available24hAgo ?? 0) - (input.availableNow ?? 0)
            return "About \(ByteFormat.string(drop)) of free space went in the last day. Open Tidy → Monitor to see what grew."
        case .hotMac: return "The Mac is hot and may slow itself down. Open Tidy → Performance to see what is using the CPU."
        case .longUptime: return "This Mac has not restarted for 3 weeks. A restart clears stuck background work."
        }
    }
}
