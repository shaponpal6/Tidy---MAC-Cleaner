import Foundation

/// Measures real on-disk usage (safety rule 8) without downloading iCloud
/// files (safety rule 7).
public struct FileSizer: Sendable {
    /// SF_DATALESS from <sys/stat.h>: an iCloud placeholder with no local data.
    static let datalessFlag: UInt32 = 0x4000_0000

    public struct Measurement: Sendable {
        public var bytes: Int64 = 0
        public var fileCount: Int = 0
        public var newestModification: Date?
        public var skippedCloudOnly: Int = 0
        public var unreadable: Int = 0
    }

    /// Tracks hard links and APFS clones already counted, so nothing is
    /// counted twice across items of one scan.
    public final class Ledger: @unchecked Sendable {
        private var inodes = Set<String>()
        private var contentIDs = Set<String>()
        private let lock = NSLock()

        public init() {}

        /// Returns true the first time this physical data is seen.
        func claim(device: Int64, inode: UInt64, linkCount: UInt16, contentID: Int64?, mayShare: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if linkCount > 1 {
                let key = "\(device):\(inode)"
                if inodes.contains(key) { return false }
                inodes.insert(key)
            }
            if mayShare, let contentID {
                let key = "\(device):\(contentID)"
                if contentIDs.contains(key) { return false }
                contentIDs.insert(key)
            }
            return true
        }
    }

    static let keys: [URLResourceKey] = [
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey, .isDirectoryKey,
        .isSymbolicLinkKey, .contentModificationDateKey, .mayShareFileContentKey,
        .fileContentIdentifierKey
    ]

    public static func isCloudOnly(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_flags & datalessFlag != 0
    }

    /// Size of one file or a whole folder tree. Does not follow symlinks and
    /// never opens file contents.
    public static func measure(_ url: URL, ledger: Ledger = Ledger(),
                               isCancelled: () -> Bool = { Task.isCancelled }) -> Measurement {
        var result = Measurement()
        var info = stat()
        guard lstat(url.path, &info) == 0 else { result.unreadable += 1; return result }
        let isDir = (info.st_mode & S_IFMT) == S_IFDIR
        if !isDir {
            add(url, info: info, to: &result, ledger: ledger)
            return result
        }
        result.newestModification = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [],
            errorHandler: { _, _ in true })
        while let child = enumerator?.nextObject() as? URL {
            if isCancelled() { break }
            var childInfo = stat()
            guard lstat(child.path, &childInfo) == 0 else { result.unreadable += 1; continue }
            if childInfo.st_flags & datalessFlag != 0 {
                // An iCloud placeholder (file or folder): do not descend, it would download.
                result.skippedCloudOnly += 1
                if (childInfo.st_mode & S_IFMT) == S_IFDIR { enumerator?.skipDescendants() }
                continue
            }
            if (childInfo.st_mode & S_IFMT) == S_IFDIR {
                let modified = Date(timeIntervalSince1970: TimeInterval(childInfo.st_mtimespec.tv_sec))
                if result.newestModification.map({ modified > $0 }) ?? true { result.newestModification = modified }
                continue
            }
            add(child, info: childInfo, to: &result, ledger: ledger)
        }
        return result
    }

    private static func add(_ url: URL, info: stat, to result: inout Measurement, ledger: Ledger) {
        if info.st_flags & datalessFlag != 0 { result.skippedCloudOnly += 1; return }
        let values = try? url.resourceValues(forKeys: Set(keys))
        let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        if result.newestModification.map({ modified > $0 }) ?? true { result.newestModification = modified }
        result.fileCount += 1
        let isNew = ledger.claim(device: Int64(info.st_dev), inode: UInt64(info.st_ino),
                                 linkCount: UInt16(truncatingIfNeeded: info.st_nlink),
                                 contentID: values?.fileContentIdentifier,
                                 mayShare: values?.mayShareFileContent ?? false)
        guard isNew else { return }
        // Allocated blocks, not logical length: sparse files and compressed
        // files are counted as what they really occupy.
        let allocated = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? Int(info.st_blocks) * 512
        result.bytes += Int64(allocated)
    }
}
