import Foundation
import UniformTypeIdentifiers

public enum FileKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case video, audio, image, archive, diskImage, document, app, libraries, other
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .video: "Video".tr
        case .audio: "Audio".tr
        case .image: "Images".tr
        case .archive: "Archives".tr
        case .diskImage: "Disk images".tr
        case .document: "Documents".tr
        case .app: "Apps".tr
        case .libraries: "Project libraries".tr
        case .other: "Other".tr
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
        case .libraries: "shippingbox"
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

    /// Name shown to people: libraries read "Website libraries — my-site".
    public var displayName: String {
        guard kind == .libraries else { return url.lastPathComponent }
        let what = PlainLanguage.folder(url.lastPathComponent)?.title ?? url.lastPathComponent
        return "\(what) — \(url.deletingLastPathComponent().lastPathComponent)"
    }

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

    /// Program files of everything running now: never offered for removal.
    static func runningPrograms() -> Set<String> {
        Set(ProcessInspector.allPIDs().compactMap { ProcessInspector.executablePath($0)?.lowercased() })
    }

    public func scan(minimumBytes: Int64, exclusions: [URL], runningPrograms: Set<String>? = nil,
                     onProgress: @escaping @Sendable (String, Int) -> Void = { _, _ in }) async throws -> [LargeFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .totalFileAllocatedSizeKey,
                                      .fileAllocatedSizeKey, .contentModificationDateKey, .contentAccessDateKey,
                                      .isSymbolicLinkKey]
        var results: [LargeFile] = []
        let running = runningPrograms ?? (env.isLive ? LargeFileScanner.runningPrograms() : [])
        let ledger = FileSizer.Ledger()
        var visited = 0
        for root in roots() {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [],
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
                // A project folder: its own files are never listed, only the
                // libraries it can rebuild (node_modules, Pods, .venv...).
                if (info.st_mode & S_IFMT) == S_IFDIR, isProjectRoot(url) {
                    for lib in libraryFolders(in: url, depth: 0) {
                        guard lib.bytes >= minimumBytes else { continue }
                        results.append(lib)
                    }
                    enumerator.skipDescendants(); continue
                }
                if info.st_flags & FileSizer.datalessFlag != 0 {
                    if (info.st_mode & S_IFMT) == S_IFDIR { enumerator.skipDescendants() }
                    continue   // iCloud-only: not on this disk, and must not download
                }
                guard (info.st_mode & S_IFMT) == S_IFREG else { continue }
                // Cheap test first: reading the file's details is the slow part.
                // (Compressed files report few blocks and are never this big on disk.)
                guard Int64(info.st_blocks) * 512 >= minimumBytes else { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                let allocated = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? Int(info.st_blocks) * 512)
                guard allocated >= minimumBytes else { continue }
                if running.contains(url.path.lowercased()) { continue }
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

extension LargeFileScanner {
    static let projectMarkers = ["package.json", "Package.swift", "pubspec.yaml", "build.gradle", "build.gradle.kts",
                                 "settings.gradle", "settings.gradle.kts", "Cargo.toml", "pom.xml", "composer.json",
                                 "pyproject.toml", "requirements.txt", "Gemfile", "go.mod", "Podfile", "CMakeLists.txt",
                                 ".git"]
    /// Rebuildable library folders, with the file that proves they belong to a project.
    static let libraryNames: [String: [String]] = [
        "node_modules": ["package.json"], "Pods": ["Podfile"], ".venv": [], "venv": ["pyvenv.cfg"],
        ".dart_tool": ["pubspec.yaml"], ".next": ["package.json"], ".nuxt": ["package.json"]
    ]

    /// True when the folder looks like a software project. The home folder and
    /// its ordinary top-level folders never count.
    public func isProjectRoot(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent()
        if url.isSamePath(as: env.home) { return false }
        if parent.isSamePath(as: env.home),
           ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications"].contains(url.lastPathComponent) {
            return false
        }
        let fm = FileManager.default
        return LargeFileScanner.projectMarkers.contains { fm.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    /// Library folders inside a project (a few levels deep for monorepos).
    func libraryFolders(in project: URL, depth: Int) -> [LargeFile] {
        let fm = FileManager.default
        guard depth <= 3, let names = try? fm.contentsOfDirectory(atPath: project.path) else { return [] }
        var found: [LargeFile] = []
        for name in names.sorted() where name != ".git" {
            let url = project.appendingPathComponent(name)
            guard PathPattern.isRealDirectory(url) else { continue }
            if let needs = LargeFileScanner.libraryNames[name] {
                let ok = needs.isEmpty || needs.contains { fm.fileExists(atPath: project.appendingPathComponent($0).path) }
                if ok {
                    let m = FileSizer.measure(url)
                    if m.bytes > 0 {
                        found.append(LargeFile(url: url, bytes: m.bytes, kind: .libraries, modified: m.newestModification,
                                               lastOpened: nil, identity: FileIdentity.of(url)))
                    }
                }
                continue
            }
            if name.hasPrefix(".") || ["build", "dist", "target", "Library", "Pods"].contains(name) { continue }
            found += libraryFolders(in: url, depth: depth + 1)
        }
        return found
    }
}

public enum AgeFilter: String, CaseIterable, Identifiable, Sendable {
    case any, month, quarter, year
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .any: "Any age".tr
        case .month: "Older than 1 month".tr
        case .quarter: "Older than 3 months".tr
        case .year: "Older than 1 year".tr
        }
    }
    public func accepts(_ date: Date?, now: Date = Date()) -> Bool {
        guard self != .any else { return true }
        guard let date else { return true }
        let days: Double = self == .month ? 30 : self == .quarter ? 90 : 365
        return now.timeIntervalSince(date) >= days * 86_400
    }
}
