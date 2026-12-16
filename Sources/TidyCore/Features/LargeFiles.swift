import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case video, audio, image, archive, diskImage, document, app, other
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .image: "Images"
        case .archive: "Archives"
        case .diskImage: "Disk images"
        case .document: "Documents"
        case .app: "Apps"
        case .other: "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .video: "film"
        case .audio: "waveform"
        case .image: "photo"
        case .archive: "archivebox"
        case .diskImage: "externaldrive"
        case .document: "doc.text"
        case .app: "app"
        case .other: "doc"
        }
    }

    static func of(_ url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if ["dmg", "iso", "img", "sparseimage", "vmdk", "qcow2", "vdi", "raw"].contains(ext) { return .diskImage }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .archive) || ["zip", "rar", "7z", "tar", "gz", "xz", "bz2", "tgz"].contains(ext) { return .archive }
        if type.conforms(to: .application) || type.conforms(to: .applicationBundle) { return .app }
        if type.conforms(to: .pdf) || type.conforms(to: .presentation) || type.conforms(to: .spreadsheet) ||
            type.conforms(to: .text) { return .document }
        return .other
    }
}

public struct LargeFile: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let bytes: Int64
    public let kind: FileKind
    public let modified: Date?
    public let lastOpened: Date?
    public let identity: FileIdentity?

    public var picked: PickedFile { PickedFile(url: url, bytes: bytes, identity: identity) }
}

/// Finds big files across the user's own folders for hand-picking.
/// Never looks inside packages (Photos library, Final Cut library, apps),
/// never inside ~/Library, and never downloads iCloud-only files.
public struct LargeFileScanner: Sendable {
    public let env: TidyEnvironment

    public init(env: TidyEnvironment) { self.env = env }

    public func roots() -> [URL] {
        var roots = [env.home]
        if env.isLive { roots.append(URL(fileURLWithPath: "/Users/Shared")) }
        return roots
    }

    public func scan(minimumBytes: Int64, exclusions: [URL],
                     onProgress: @escaping @Sendable (String, Int) -> Void = { _, _ in }) async throws -> [LargeFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .totalFileAllocatedSizeKey,
                                      .fileAllocatedSizeKey, .contentModificationDateKey, .contentAccessDateKey,
                                      .isSymbolicLinkKey]
        var results: [LargeFile] = []
        let ledger = FileSizer.Ledger()
        var visited = 0
        for root in roots() {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            while let url = enumerator.nextObject() as? URL {
                visited += 1
                if visited % 2000 == 0 {
                    try Task.checkCancellation()
                    onProgress(url.deletingLastPathComponent().path, results.count)
                }
                let name = url.lastPathComponent
                // Skip ~/Library, the Trash, and Locked locations entirely.
                if url.deletingLastPathComponent().isSamePath(as: env.home),
                   name == "Library" || name == ".Trash" {
                    enumerator.skipDescendants(); continue
                }
                if PathValidator.lockedComponentNames.contains(name.lowercased()) {
                    enumerator.skipDescendants(); continue
                }
                if exclusions.contains(where: { url.isSameOrDescendant(of: $0) }) {
                    enumerator.skipDescendants(); continue
                }
                var info = stat()
                guard lstat(url.path, &info) == 0 else { continue }
                if info.st_flags & FileSizer.datalessFlag != 0 {
                    if (info.st_mode & S_IFMT) == S_IFDIR { enumerator.skipDescendants() }
                    continue   // iCloud-only: not on this disk, and must not download
                }
                guard (info.st_mode & S_IFMT) == S_IFREG else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                let allocated = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? Int(info.st_blocks) * 512)
                guard allocated >= minimumBytes else { continue }
                guard ledger.claim(device: Int64(info.st_dev), inode: UInt64(info.st_ino),
                                   linkCount: UInt16(truncatingIfNeeded: info.st_nlink), contentID: nil, mayShare: false) else { continue }
                results.append(LargeFile(url: url, bytes: allocated, kind: FileKind.of(url),
                                         modified: values?.contentModificationDate,
                                         lastOpened: values?.contentAccessDate,
                                         identity: FileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino))))
            }
        }
        return results.sorted { $0.bytes > $1.bytes }
    }
}

public enum AgeFilter: String, CaseIterable, Identifiable, Sendable {
    case any, month, quarter, year
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .any: "Any age"
        case .month: "Older than 1 month"
        case .quarter: "Older than 3 months"
        case .year: "Older than 1 year"
        }
    }
    public func accepts(_ date: Date?, now: Date = Date()) -> Bool {
        guard self != .any else { return true }
        guard let date else { return true }
        let days: Double = self == .month ? 30 : self == .quarter ? 90 : 365
        return now.timeIntervalSince(date) >= days * 86_400
    }
}
