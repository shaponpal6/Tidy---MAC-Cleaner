import Foundation

/// Which engine removed something.
public enum CleanOrigin: String, Codable, Sendable {
    case smartScan
    /// Only for history written by Tidy 0.1. Tidy no longer cleans on its own.
    case scheduled
    case largeFiles
    case duplicates
    case apps
    case explorer
    case appData
    case downloads
    case devTools
    case admin

    public var displayName: String {
        switch self {
        case .smartScan: "Quick / Deep Scan".tr
        case .scheduled: "Automatic clean (old version)".tr
        case .largeFiles: "Large Files".tr
        case .duplicates: "Duplicates".tr
        case .apps: "Apps".tr
        case .explorer: "Space Explorer".tr
        case .appData: "App Data".tr
        case .downloads: "Downloads".tr
        case .devTools: "Developer Tools".tr
        case .admin: "System (administrator)".tr
        }
    }
}

public struct HistoryItem: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var title: String
    public var originalPath: String
    /// Where the item sits in the Trash, so it can be put back.
    public var trashPath: String?
    public var mode: DeletionMode
    public var bytes: Int64
    public var category: CategoryID?
    public var restored: Bool

    public init(id: UUID = UUID(), title: String, originalPath: String, trashPath: String?,
                mode: DeletionMode, bytes: Int64, category: CategoryID?, restored: Bool = false) {
        self.id = id
        self.title = title
        self.originalPath = originalPath
        self.trashPath = trashPath
        self.mode = mode
        self.bytes = bytes
        self.category = category
        self.restored = restored
    }
}

public struct HistoryEntry: Codable, Sendable, Identifiable, Hashable {
    public var id: UUID
    public var date: Date
    public var origin: CleanOrigin
    public var dryRun: Bool
    public var items: [HistoryItem]
    /// Deleted permanently: this space is really free now.
    public var freedPermanently: Int64
    /// Moved to the Trash: still on disk until the Trash is emptied.
    public var movedToTrash: Int64
    /// Change in the volume's free space measured before and after.
    public var measuredFreeChange: Int64?
    public var skippedCount: Int

    public init(id: UUID = UUID(), date: Date, origin: CleanOrigin, dryRun: Bool, items: [HistoryItem],
                freedPermanently: Int64, movedToTrash: Int64, measuredFreeChange: Int64?, skippedCount: Int) {
        self.id = id
        self.date = date
        self.origin = origin
        self.dryRun = dryRun
        self.items = items
        self.freedPermanently = freedPermanently
        self.movedToTrash = movedToTrash
        self.measuredFreeChange = measuredFreeChange
        self.skippedCount = skippedCount
    }
}

/// What past cleans add up to. Practice runs do not count, and an item that was
/// put back no longer counts as moved to the Trash.
public struct CleanTotals: Sendable, Equatable {
    public var freed: Int64 = 0
    public var trashed: Int64 = 0
    public var cleans = 0

    public init(_ entries: [HistoryEntry], since: Date = .distantPast) {
        for entry in entries where !entry.dryRun && entry.date >= since {
            let inTrash = entry.items.filter { $0.mode == .trash && !$0.restored }.reduce(0) { $0 + $1.bytes }
            guard entry.freedPermanently > 0 || inTrash > 0 else { continue }
            freed += entry.freedPermanently
            trashed += inTrash
            cleans += 1
        }
    }

    public static func thisMonth(_ entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current) -> CleanTotals {
        CleanTotals(entries, since: calendar.dateInterval(of: .month, for: now)?.start ?? now)
    }
}

public enum RestoreError: Error, CustomStringConvertible, Equatable {
    case notInTrash
    case trashItemMissing
    case destinationTaken
    case failed(String)

    public var description: String {
        switch self {
        case .notInTrash: "This item was deleted permanently, not moved to the Trash."
        case .trashItemMissing: "It is no longer in the Trash."
        case .destinationTaken: "Something else now exists at the original location."
        case .failed(let message): message
        }
    }
}

/// The deletion log at ~/Library/Logs/Tidy/history.json (safety rule 10).
/// Entries are only ever added or marked restored; the file is never deleted,
/// and PathValidator refuses any path that is or contains it.
public actor HistoryStore {
    public let file: URL
    private var cache: [HistoryEntry]?

    public init(env: TidyEnvironment) {
        file = env.historyFile
    }

    public func entries() -> [HistoryEntry] {
        if let cache { return cache }
        let loaded: [HistoryEntry]
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder.tidy.decode([HistoryEntry].self, from: data) {
            loaded = decoded
        } else {
            loaded = []
        }
        cache = loaded
        return loaded
    }

    public func append(_ entry: HistoryEntry) throws {
        var all = entries()
        all.append(entry)
        try write(all)
    }

    /// Moves a trashed item back to where it came from.
    public func restore(entryID: UUID, itemID: UUID) throws {
        var all = entries()
        guard let e = all.firstIndex(where: { $0.id == entryID }),
              let i = all[e].items.firstIndex(where: { $0.id == itemID }) else { return }
        let item = all[e].items[i]
        guard item.mode == .trash, let trashPath = item.trashPath, !all[e].dryRun else { throw RestoreError.notInTrash }
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashPath) else { throw RestoreError.trashItemMissing }
        guard !fm.fileExists(atPath: item.originalPath) else { throw RestoreError.destinationTaken }
        do {
            try fm.createDirectory(at: URL(fileURLWithPath: item.originalPath).deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(atPath: trashPath, toPath: item.originalPath)
        } catch {
            throw RestoreError.failed(error.localizedDescription)
        }
        all[e].items[i].restored = true
        try write(all)
    }

    private func write(_ all: [HistoryEntry]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder.tidy.encode(all)
        try data.write(to: file, options: .atomic)
        cache = all
    }
}
