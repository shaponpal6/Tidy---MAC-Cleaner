import Foundation
import CryptoKit

public struct DuplicateFile: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let bytes: Int64
    public let modified: Date?
    public let identity: FileIdentity?

    public init(url: URL, bytes: Int64, modified: Date?, identity: FileIdentity?) {
        self.url = url
        self.bytes = bytes
        self.modified = modified
        self.identity = identity
    }
}

/// Files with identical content. At least one copy is always kept.
public struct DuplicateGroup: Identifiable, Sendable, Hashable {
    public let id: String          // the content hash
    public let files: [DuplicateFile]

    public init(id: String, files: [DuplicateFile]) {
        self.id = id
        self.files = files
    }
    public var fileSize: Int64 { files.first?.bytes ?? 0 }
    /// Space freed if every copy but one is removed.
    public var reclaimable: Int64 { fileSize * Int64(max(0, files.count - 1)) }

    /// The copy suggested to keep: the oldest, so the original stays.
    public var suggestedKeeper: DuplicateFile? {
        files.min { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
    }
}

public enum DuplicateSelectionError: Error, Equatable, CustomStringConvertible {
    case wouldRemoveEveryCopy(groupID: String)
    case notInGroup(URL)

    public var description: String {
        switch self {
        case .wouldRemoveEveryCopy: "At least one copy of every file must be kept."
        case .notInGroup(let url): "\(url.lastPathComponent) is not part of a duplicate group."
        }
    }
}

public struct DuplicateFinder: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    /// Finds identical files: same size, then same first 64 KB, then same
    /// SHA-256 of the whole file. Hard links and APFS clones of each other
    /// are not duplicates (removing one frees nothing) and are ignored.
    public func scan(roots: [URL], minimumBytes: Int64, exclusions: [URL],
                     onProgress: @escaping @Sendable (String) -> Void = { _ in }) async throws -> [DuplicateGroup] {
        // 1. Group by size.
        var bySize: [Int64: [DuplicateFile]] = [:]
        var seenPhysical = Set<String>()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .mayShareFileContentKey,
                                      .fileContentIdentifierKey]
        var visited = 0
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants, .skipsHiddenFiles],
                errorHandler: { _, _ in true }) else { continue }
            while let url = enumerator.nextObject() as? URL {
                visited += 1
                if visited % 2000 == 0 { try Task.checkCancellation(); onProgress(url.deletingLastPathComponent().path) }
                if url.deletingLastPathComponent().isSamePath(as: env.home) && url.lastPathComponent == "Library" {
                    enumerator.skipDescendants(); continue
                }
                if exclusions.contains(where: { url.isSameOrDescendant(of: $0) }) { enumerator.skipDescendants(); continue }
                var info = stat()
                guard lstat(url.path, &info) == 0 else { continue }
                if info.st_flags & FileSizer.datalessFlag != 0 {
                    if (info.st_mode & S_IFMT) == S_IFDIR { enumerator.skipDescendants() }
                    continue
                }
                guard (info.st_mode & S_IFMT) == S_IFREG, Int64(info.st_size) >= minimumBytes else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                var physical = "\(info.st_dev):\(info.st_ino)"
                if values?.mayShareFileContent == true, let content = values?.fileContentIdentifier {
                    physical = "\(info.st_dev):c\(content)"
                }
                guard !seenPhysical.contains(physical) else { continue }
                seenPhysical.insert(physical)
                let file = DuplicateFile(url: url, bytes: Int64(info.st_size), modified: values?.contentModificationDate,
                                         identity: FileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino)))
                bySize[file.bytes, default: []].append(file)
            }
        }
        // 2. Partial hash, then 3. full hash, only where sizes match.
        var groups: [DuplicateGroup] = []
        for (_, sameSize) in bySize where sameSize.count > 1 {
            try Task.checkCancellation()
            let byHead = Dictionary(grouping: sameSize) { DuplicateFinder.hash($0.url, limit: 65_536) ?? UUID().uuidString }
            for (_, sameHead) in byHead where sameHead.count > 1 {
                let byFull = Dictionary(grouping: sameHead) { DuplicateFinder.hash($0.url, limit: nil) ?? UUID().uuidString }
                for (digest, same) in byFull where same.count > 1 {
                    onProgress(same[0].url.deletingLastPathComponent().path)
                    groups.append(DuplicateGroup(id: digest, files: same.sorted { $0.url.path < $1.url.path }))
                }
            }
        }
        return groups.sorted { $0.reclaimable > $1.reclaimable }
    }

    /// SHA-256 of the first `limit` bytes, or the whole file.
    public static func hash(_ url: URL, limit: Int?) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            let chunk = min(1 << 20, remaining)
            guard let data = try? handle.read(upToCount: chunk), !data.isEmpty else { break }
            hasher.update(data: data)
            remaining -= data.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Refuses any selection that would remove every copy of a file.
    public static func validate(selection: Set<URL>, groups: [DuplicateGroup]) throws {
        let all = Set(groups.flatMap { $0.files.map(\.url) })
        for url in selection where !all.contains(url) { throw DuplicateSelectionError.notInGroup(url) }
        for group in groups {
            let kept = group.files.filter { !selection.contains($0.url) }
            if kept.isEmpty { throw DuplicateSelectionError.wouldRemoveEveryCopy(groupID: group.id) }
        }
    }

    /// For the Cleaner's last check: the copies kept in this file's group
    /// must still exist with the same content before this one is trashed.
    public static func keeperCheck(selection: Set<URL>, groups: [DuplicateGroup]) -> @Sendable (URL) -> String? {
        var keepersByFile: [String: [URL]] = [:]
        for group in groups {
            let keepers = group.files.filter { !selection.contains($0.url) }.map(\.url)
            for file in group.files where selection.contains(file.url) {
                keepersByFile[(PathValidator.realPath(file.url) ?? file.url).path.lowercased()] = keepers
            }
        }
        return { target in
            let key = (PathValidator.realPath(target) ?? target).path.lowercased()
            guard let keepers = keepersByFile[key], !keepers.isEmpty else { return "No copy would be kept" }
            let targetHead = DuplicateFinder.hash(target, limit: 65_536)
            let alive = keepers.contains { keeper in
                FileManager.default.fileExists(atPath: keeper.path) &&
                    DuplicateFinder.hash(keeper, limit: 65_536) == targetHead
            }
            return alive ? nil : "The copy being kept is gone or changed"
        }
    }
}
