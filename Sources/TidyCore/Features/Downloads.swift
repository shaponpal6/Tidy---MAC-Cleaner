import Foundation

/// One top-level item in ~/Downloads.
public struct DownloadItem: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let bytes: Int64
    public let kind: FileKind
    public let isFolder: Bool
    public let added: Date?
    public let identity: FileIdentity?
    /// Why this looks removable, if it does.
    public let hints: [String]

    public var picked: PickedFile { PickedFile(url: url, bytes: bytes, identity: identity) }
}

/// Lists everything in Downloads with a hint where it is likely clutter:
/// "name (1).ext" copies, an archive next to its extracted folder, old
/// installers. Nothing is selected for the user.
public struct DownloadsScanner: Sendable {
    public let env: TidyEnvironment
    public init(env: TidyEnvironment) { self.env = env }

    public var folder: URL { env.homePath("Downloads") }

    public func scan(exclusions: [URL], now: Date = Date()) async throws -> [DownloadItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .addedToDirectoryDateKey, .contentModificationDateKey]
        let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])) ?? []
        let names = Set(entries.map { $0.lastPathComponent.lowercased() })
        let ledger = FileSizer.Ledger()
        var items: [DownloadItem] = []
        for url in entries {
            try Task.checkCancellation()
            let name = url.lastPathComponent
            if name == ".DS_Store" || name == ".localized" || name.hasPrefix(".") { continue }
            if exclusions.contains(where: { url.isSameOrDescendant(of: $0) }) { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let m = FileSizer.measure(url, ledger: ledger)
            guard m.bytes > 0 else { continue }
            let date = values?.addedToDirectoryDate ?? values?.contentModificationDate
            let isFolder = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            let kind = isFolder ? FileKind.other : FileKind.of(url)
            var hints: [String] = []
            let ext = url.pathExtension
            let stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
            if let range = stem.range(of: #" \(\d+\)$"#, options: .regularExpression) {
                let original = String(stem[stem.startIndex..<range.lowerBound]) + (ext.isEmpty ? "" : "." + ext)
                hints.append(names.contains(original.lowercased()) ? "Copy of “\(original)”" : "Numbered copy (1)")
            }
            if ["zip", "tar", "gz", "tgz", "7z", "rar"].contains(ext.lowercased()), names.contains(stem.lowercased()) {
                hints.append("Already extracted next to it")
            }
            if [.diskImage].contains(kind) || ["pkg", "mpkg", "dmg", "xip", "ipsw", "apk"].contains(ext.lowercased()) {
                hints.append("Installer")
            }
            if let date, now.timeIntervalSince(date) > 90 * 86_400 { hints.append("Older than 3 months") }
            items.append(DownloadItem(url: url, bytes: m.bytes, kind: kind, isFolder: isFolder,
                                      added: date, identity: FileIdentity.of(url), hints: hints))
        }
        return items.sorted { $0.bytes > $1.bytes }
    }
}
