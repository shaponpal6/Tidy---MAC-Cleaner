import Foundation

/// Free and total space of a volume.
public struct DiskInfo: Sendable, Codable, Equatable {
    public let total: Int64
    /// What Finder calls "available" (includes purgeable space).
    public let available: Int64
    /// Space that is free right now, without purging anything.
    public let freeNow: Int64

    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: Int64, available: Int64, freeNow: Int64) {
        self.total = total
        self.available = available
        self.freeNow = freeNow
    }

    public static func read(volume: URL = URL(fileURLWithPath: "/")) -> DiskInfo? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey,
                                         .volumeAvailableCapacityKey]
        guard let values = try? volume.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        let important = values.volumeAvailableCapacityForImportantUsage ?? free
        return DiskInfo(total: Int64(total), available: important, freeNow: free)
    }
}

/// Daily free-space samples for the Dashboard's 30-day graph.
public struct FreeSpaceSample: Codable, Sendable, Identifiable, Equatable {
    public var id: Date { day }
    public let day: Date
    public let available: Int64
}

public actor FreeSpaceHistory {
    private let file: URL
    private var samples: [FreeSpaceSample] = []
    private var loaded = false

    public init(env: TidyEnvironment) {
        file = env.supportDirectory.appendingPathComponent("free-space.json")
    }

    public func all() -> [FreeSpaceSample] {
        loadIfNeeded()
        return samples
    }

    /// Keeps one sample per day (the latest), 60 days at most.
    public func record(_ info: DiskInfo, at date: Date = Date()) {
        loadIfNeeded()
        let day = Calendar.current.startOfDay(for: date)
        samples.removeAll { $0.day == day }
        samples.append(FreeSpaceSample(day: day, available: info.available))
        samples.sort { $0.day < $1.day }
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }
        save()
    }

    public func last(days: Int, from date: Date = Date()) -> [FreeSpaceSample] {
        loadIfNeeded()
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: date) ?? date
        return samples.filter { $0.day >= cutoff }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder.tidy.decode([FreeSpaceSample].self, from: data) {
            samples = decoded
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder.tidy.encode(samples) { try? data.write(to: file, options: .atomic) }
    }
}

extension JSONEncoder {
    static var tidy: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var tidy: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
