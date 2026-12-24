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
        private struct Key: Hashable { let device: Int64, number: Int64 }
        private var inodes = Set<Key>()
        private var contentIDs = Set<Key>()
        private let lock = NSLock()

        public init() {}

        /// Returns true the first time this physical data is seen.
        func claim(device: Int64, inode: UInt64, linkCount: UInt16, contentID: Int64?, mayShare: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            if linkCount > 1 {
                let key = Key(device: device, number: Int64(bitPattern: inode))
                if inodes.contains(key) { return false }
                inodes.insert(key)
            }
            if mayShare, let contentID {
                let key = Key(device: device, number: contentID)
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
                               isCancelled: (@Sendable () -> Bool)? = nil) -> Measurement {
        var result = Measurement()
        var info = stat()
        guard lstat(url.path, &info) == 0 else { result.unreadable += 1; return result }
        let isDir = (info.st_mode & S_IFMT) == S_IFDIR
        if !isDir {
            add(url, info: info, to: &result, ledger: ledger)
            return result
        }
        result.newestModification = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        // Task.isCancelled is not visible on the helper threads, so hand them the task.
        withUnsafeCurrentTask { task in
            walk(url.path, device: info.st_dev, into: &result, ledger: ledger,
                 isCancelled: { isCancelled?() ?? task?.isCancelled ?? false })
        }
        return result
    }

    /// Walks a tree with getattrlistbulk, which returns the details of a whole
    /// batch of files in one call. Asking file by file is several times slower.
    /// Folders are shared out between a few threads.
    private static func walk(_ root: String, device: dev_t, into result: inout Measurement,
                             ledger: Ledger, isCancelled: () -> Bool) {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_ERROR)
            | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_FLAGS) | attrgroup_t(ATTR_CMN_FILEID)
        request.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_CLONEID) | attrgroup_t(ATTR_CMNEXT_EXT_FLAGS)

        let queue = FolderQueue(root)
        let totals = NSLock()
        var total = result
        var newest = result.newestModification?.timeIntervalSince1970 ?? 0
        // All threads finish before this returns, so the closure does not escape.
        withoutActuallyEscaping(isCancelled) { isCancelled in
            DispatchQueue.concurrentPerform(iterations: min(4, ProcessInfo.processInfo.activeProcessorCount)) { _ in
                var request = request
                var part = Measurement()
                var latest: TimeInterval = 0
                let size = 128 * 1024
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
                defer { buffer.deallocate() }

                while let folder = queue.take() {
                    var subfolders: [String] = []
                    defer { queue.finished(adding: subfolders) }
                    if isCancelled() { continue }
                    let fd = open(folder, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                    guard fd >= 0 else { part.unreadable += 1; continue }
                    defer { close(fd) }
                    while true {
                        let count = getattrlistbulk(fd, &request, buffer, size, UInt64(FSOPT_ATTR_CMN_EXTENDED))
                        if count < 0 { part.unreadable += 1 }
                        if count <= 0 { break }
                        var entry = UnsafeRawPointer(buffer)
                        for _ in 0..<count {
                            var field = entry + 4
                            entry += Int(entry.loadUnaligned(as: UInt32.self))
                            func read<T>(_ type: T.Type) -> T {
                                defer { field += MemoryLayout<T>.size }
                                return field.loadUnaligned(as: T.self)
                            }
                            let got = read(attribute_set_t.self)
                            func has(_ group: attrgroup_t, _ bit: Int32) -> Bool { group & attrgroup_t(bitPattern: bit) != 0 }
                            if has(got.commonattr, ATTR_CMN_ERROR), read(UInt32.self) != 0 { part.unreadable += 1; continue }
                            guard has(got.commonattr, ATTR_CMN_NAME) else { part.unreadable += 1; continue }
                            let nameField = field
                            let reference = read(attrreference_t.self)
                            let name = String(cString: (nameField + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                            let dev = has(got.commonattr, ATTR_CMN_DEVID) ? read(dev_t.self) : device
                            let type = has(got.commonattr, ATTR_CMN_OBJTYPE) ? read(UInt32.self) : 0
                            let modified = has(got.commonattr, ATTR_CMN_MODTIME) ? read(timespec.self).tv_sec : 0
                            let flags = has(got.commonattr, ATTR_CMN_FLAGS) ? read(UInt32.self) : 0
                            let inode = has(got.commonattr, ATTR_CMN_FILEID) ? read(UInt64.self) : 0
                            let isFolder = type == VDIR.rawValue
                            let links = has(got.fileattr, ATTR_FILE_LINKCOUNT) ? read(UInt32.self) : 1
                            let allocated = has(got.fileattr, ATTR_FILE_ALLOCSIZE) ? read(Int64.self) : 0
                            let cloneID = has(got.forkattr, ATTR_CMNEXT_CLONEID) ? read(Int64.self) : nil
                            let extended = has(got.forkattr, ATTR_CMNEXT_EXT_FLAGS) ? read(UInt64.self) : 0

                            if flags & datalessFlag != 0 {
                                // An iCloud placeholder (file or folder): do not descend, it would download.
                                part.skippedCloudOnly += 1
                                continue
                            }
                            latest = max(latest, TimeInterval(modified))
                            if isFolder {
                                // Another disk mounted inside the folder is not part of it.
                                if dev == device { subfolders.append(folder + "/" + name) }
                                continue
                            }
                            part.fileCount += 1
                            if ledger.claim(device: Int64(dev), inode: inode, linkCount: UInt16(truncatingIfNeeded: links),
                                            contentID: cloneID, mayShare: extended & UInt64(EF_MAY_SHARE_BLOCKS) != 0) {
                                part.bytes += allocated
                            }
                        }
                    }
                }

                totals.lock(); defer { totals.unlock() }
                total.bytes += part.bytes
                total.fileCount += part.fileCount
                total.skippedCloudOnly += part.skippedCloudOnly
                total.unreadable += part.unreadable
                newest = max(newest, latest)
            }
        }
        total.newestModification = Date(timeIntervalSince1970: newest)
        result = total
    }

    /// Folders waiting to be read. A thread waits while another may still add some.
    private final class FolderQueue: @unchecked Sendable {
        private var folders: [String]
        private var busy = 0
        private let condition = NSCondition()

        init(_ root: String) { folders = [root] }

        func take() -> String? {
            condition.lock(); defer { condition.unlock() }
            while folders.isEmpty && busy > 0 { condition.wait() }
            guard let next = folders.popLast() else { return nil }
            busy += 1
            return next
        }

        func finished(adding more: [String]) {
            condition.lock(); defer { condition.unlock() }
            folders += more
            busy -= 1
            condition.broadcast()
        }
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
