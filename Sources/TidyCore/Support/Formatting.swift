import Foundation

public enum ByteFormat {
    /// "12.4 GB" using decimal units, like Finder.
    public static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.includesActualByteCount = false
        return formatter.string(fromByteCount: max(0, bytes))
    }

    /// Gigabytes as a Double (decimal), for charts and thresholds.
    public static func gigabytes(_ bytes: Int64) -> Double {
        Double(bytes) / 1_000_000_000
    }

    public static func bytes(gigabytes: Double) -> Int64 {
        Int64(gigabytes * 1_000_000_000)
    }
}

extension URL {
    /// Path components, standardized, without a trailing slash.
    var tidyComponents: [String] {
        standardizedFileURL.pathComponents.filter { $0 != "/" }
    }

    /// Case-insensitive "is `self` equal to or inside `ancestor`".
    /// APFS volumes are case-insensitive by default, so every safety
    /// comparison folds case (safety rule 5).
    func isSameOrDescendant(of ancestor: URL) -> Bool {
        let mine = tidyComponents.map { $0.lowercased() }
        let theirs = ancestor.tidyComponents.map { $0.lowercased() }
        guard mine.count >= theirs.count else { return false }
        return Array(mine.prefix(theirs.count)) == theirs
    }

    /// Strictly inside `ancestor` (not equal).
    func isStrictDescendant(of ancestor: URL) -> Bool {
        isSameOrDescendant(of: ancestor) && tidyComponents.count > ancestor.tidyComponents.count
    }

    func isSamePath(as other: URL) -> Bool {
        tidyComponents.map { $0.lowercased() } == other.tidyComponents.map { $0.lowercased() }
    }
}
