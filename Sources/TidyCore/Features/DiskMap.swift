import Foundation

/// One rectangle in the Disk Map treemap.
public struct DiskNode: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let bytes: Int64
    public let isDirectory: Bool
    public let isPackage: Bool

    /// Can the user drill into it?
    public var canOpen: Bool { isDirectory && !isPackage }
}

/// Measures the children of one folder, for drilling in one level at a time.
public actor DiskMapper {
    private var cache: [String: [DiskNode]] = [:]
    public init() {}

    public func children(of folder: URL, refresh: Bool = false) async throws -> [DiskNode] {
        let key = folder.standardizedFileURL.path
        if !refresh, let cached = cache[key] { return cached }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [])) ?? []
        let ledger = FileSizer.Ledger()
        let nodes = try await withThrowingTaskGroup(of: DiskNode?.self) { group in
            for entry in entries {
                group.addTask {
                    try Task.checkCancellation()
                    let values = try? entry.resourceValues(forKeys: keys)
                    if values?.isSymbolicLink == true { return nil }
                    let measurement = FileSizer.measure(entry, ledger: ledger)
                    guard measurement.bytes > 0 else { return nil }
                    return DiskNode(url: entry, name: entry.lastPathComponent, bytes: measurement.bytes,
                                    isDirectory: values?.isDirectory ?? false, isPackage: values?.isPackage ?? false)
                }
            }
            var result: [DiskNode] = []
            for try await node in group { if let node { result.append(node) } }
            return result
        }
        let sorted = nodes.sorted { $0.bytes > $1.bytes }
        cache[key] = sorted
        return sorted
    }
}

/// Squarified treemap layout (Bruls, Huizing, van Wijk). Pure geometry, so
/// the app draws it and the tests can check it.
public struct TreemapRect: Sendable, Hashable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public enum Treemap {
    public static func layout(values: [Double], in rect: TreemapRect) -> [TreemapRect] {
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in TreemapRect(x: rect.x, y: rect.y, width: 0, height: 0) } }
        let area = rect.width * rect.height
        let scaled = values.map { $0 / total * area }
        var result = [TreemapRect](repeating: TreemapRect(x: 0, y: 0, width: 0, height: 0), count: values.count)
        var remaining = rect
        var index = 0
        while index < scaled.count {
            let shortSide = min(remaining.width, remaining.height)
            var row: [Int] = [index]
            var rowSum = scaled[index]
            var next = index + 1
            while next < scaled.count {
                let candidateSum = rowSum + scaled[next]
                let current = worst(row.map { scaled[$0] }, sum: rowSum, side: shortSide)
                let withNext = worst(row.map { scaled[$0] } + [scaled[next]], sum: candidateSum, side: shortSide)
                if withNext > current { break }
                row.append(next); rowSum = candidateSum; next += 1
            }
            // Lay the row along the short side.
            let horizontal = remaining.width >= remaining.height
            let thickness = shortSide > 0 ? rowSum / shortSide : 0
            var offset = 0.0
            for i in row {
                let length = thickness > 0 ? scaled[i] / thickness : 0
                if horizontal {
                    result[i] = TreemapRect(x: remaining.x, y: remaining.y + offset, width: thickness, height: length)
                } else {
                    result[i] = TreemapRect(x: remaining.x + offset, y: remaining.y, width: length, height: thickness)
                }
                offset += length
            }
            if horizontal {
                remaining = TreemapRect(x: remaining.x + thickness, y: remaining.y,
                                        width: max(0, remaining.width - thickness), height: remaining.height)
            } else {
                remaining = TreemapRect(x: remaining.x, y: remaining.y + thickness,
                                        width: remaining.width, height: max(0, remaining.height - thickness))
            }
            index = next
        }
        return result
    }

    private static func worst(_ row: [Double], sum: Double, side: Double) -> Double {
        guard let maxValue = row.max(), let minValue = row.min(), sum > 0, minValue > 0 else { return .infinity }
        let s2 = side * side, sum2 = sum * sum
        return max(s2 * maxValue / sum2, sum2 / (s2 * minValue))
    }
}
