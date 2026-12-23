import Foundation
#if canImport(AppKit)
import AppKit
#endif

// Administrator cleanups.
//
// Tidy has no background helper and never holds admin rights. Each cleanup
// builds a short script from fixed templates, with paths that passed the
// AdminValidator, and asks macOS to run it with administrator privileges.
// macOS shows its own password / Touch ID dialog every time. Nothing here
// runs without the user pressing a button and confirming.

public enum AdminKind: String, Sendable, Codable {
    case libraryCaches, libraryLogs, softwareUpdates, systemLogs, snapshot
    public var title: String {
        switch self {
        case .libraryCaches: "Shared temporary files".tr
        case .libraryLogs: "Shared activity logs".tr
        case .softwareUpdates: "Downloaded macOS updates".tr
        case .systemLogs: "Old system logs".tr
        case .snapshot: "Time Machine backup point".tr
        }
    }
    public var advice: String {
        switch self {
        case .libraryCaches: "Speed-up copies kept for all users. Apps rebuild them.".tr
        case .libraryLogs: "Activity records for all users. Only troubleshooting history is lost.".tr
        case .softwareUpdates: "Update files macOS already downloaded. It downloads them again if needed. Do not remove while an update is downloading.".tr
        case .systemLogs: "Compressed old records of what the system did.".tr
        case .snapshot: "A small local backup point. Removing it frees space, but you can no longer go back to that moment.".tr
        }
    }
}

public struct AdminItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let url: URL?
    public let name: String
    public let kind: AdminKind
    public let bytes: Int64
    public let device: Int64?
    public let inode: UInt64?
    /// For snapshots: the date part, e.g. 2026-01-02-030405.
    public let snapshotDate: String?
}

public enum AdminViolation: Error, CustomStringConvertible, Sendable {
    case outside, apple, symlinkEscape, notRotatedLog, badName, missing, changed
    public var description: String {
        switch self {
        case .outside: "Outside the folders the administrator cleanup may touch"
        case .apple: "Apple's own files are never removed"
        case .symlinkEscape: "A symlink leads outside the allowed folders"
        case .notRotatedLog: "Not a rotated log file"
        case .badName: "Unusual characters in the name"
        case .missing: "No longer exists"
        case .changed: "Changed since the scan"
        }
    }
}

/// The only paths administrator cleanup may remove: direct children of a few
/// system folders. Anything else is refused before a script is built.
public enum AdminValidator {
    public static let roots: [(path: String, kind: AdminKind)] = [
        ("/Library/Caches", .libraryCaches), ("/Library/Logs", .libraryLogs),
        ("/Library/Updates", .softwareUpdates), ("/private/var/log", .systemLogs)
    ]

    static func rotatedLog(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasSuffix(".gz") || lower.hasSuffix(".bz2") || lower.hasSuffix(".zst") { return true }
        if let dot = lower.lastIndex(of: "."), Int(lower[lower.index(after: dot)...]) != nil { return true }
        return false
    }

    /// Returns the kind and canonical path, or why it is refused.
    @discardableResult
    public static func validate(_ url: URL) throws -> (kind: AdminKind, url: URL) {
        let name = url.lastPathComponent
        guard !name.isEmpty, !name.hasPrefix("."),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw AdminViolation.badName
        }
        let raw = url.path
        guard !raw.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else { throw AdminViolation.outside }
        guard let parent = PathValidator.realPath(url.deletingLastPathComponent()) else { throw AdminViolation.missing }
        let canonical = parent.appendingPathComponent(name)
        var info = stat()
        guard lstat(canonical.path, &info) == 0 else { throw AdminViolation.missing }
        for root in roots {
            let rootURL = PathValidator.realPath(URL(fileURLWithPath: root.path)) ?? URL(fileURLWithPath: root.path)
            // Direct child only: the folder itself and deeper paths are refused.
            guard canonical.deletingLastPathComponent().isSamePath(as: rootURL) else { continue }
            if name.lowercased().hasPrefix("com.apple.") || name.lowercased() == "apple" { throw AdminViolation.apple }
            if root.kind == .systemLogs {
                guard (info.st_mode & S_IFMT) == S_IFREG, rotatedLog(name) else { throw AdminViolation.notRotatedLog }
            }
            return (root.kind, canonical)
        }
        // The caller gave a path whose parent resolves elsewhere.
        let claimedInside = roots.contains { url.deletingLastPathComponent().path == $0.path }
        throw claimedInside ? AdminViolation.symlinkEscape : AdminViolation.outside
    }
}

public struct AdminScanner: Sendable {
    public init() {}

    public func scan() async throws -> [AdminItem] {
        let fm = FileManager.default
        var items: [AdminItem] = []
        let ledger = FileSizer.Ledger()
        for root in AdminValidator.roots {
            guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for name in names.sorted() {
                try Task.checkCancellation()
                let url = URL(fileURLWithPath: root.path).appendingPathComponent(name)
                guard let ok = try? AdminValidator.validate(url) else { continue }
                let m = FileSizer.measure(ok.url, ledger: ledger)
                guard m.bytes > 0 else { continue }
                var info = stat()
                lstat(ok.url.path, &info)
                items.append(AdminItem(id: ok.url.path, url: ok.url, name: name, kind: ok.kind, bytes: m.bytes,
                                       device: Int64(info.st_dev), inode: UInt64(info.st_ino), snapshotDate: nil))
            }
        }
        for snapshot in ToolRunner.localSnapshots() {
            guard let date = AdminScript.snapshotDate(snapshot) else { continue }
            items.append(AdminItem(id: "snapshot:" + date, url: nil, name: snapshot, kind: .snapshot, bytes: 0,
                                   device: nil, inode: nil, snapshotDate: date))
        }
        return items.sorted { $0.bytes > $1.bytes }
    }
}

/// Builds the shell text that runs as administrator. Every value is either a
/// fixed command or a path/date that already passed validation, and is
/// single-quoted so it cannot add commands.
public enum AdminScript {
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// "com.apple.TimeMachine.2026-01-02-030405.local" -> "2026-01-02-030405"
    public static func snapshotDate(_ name: String) -> String? {
        guard let r = name.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        return String(name[r])
    }

    /// One line per item, each printing OK:<id> or FAIL:<id>. Files are
    /// removed only if they are still the same file (device and inode) as
    /// at scan time.
    public static func build(_ items: [AdminItem], purge: Bool) throws -> (script: String, ids: [String]) {
        var lines: [String] = []
        var ids: [String] = []
        for item in items {
            ids.append(item.id)
            let tag = quote(item.id)
            switch item.kind {
            case .snapshot:
                guard let date = item.snapshotDate, date.range(of: #"^\d{4}-\d{2}-\d{2}-\d{6}$"#, options: .regularExpression) != nil else {
                    throw AdminViolation.badName
                }
                lines.append("/usr/bin/tmutil deletelocalsnapshots \(quote(date)) >/dev/null 2>&1 && echo OK:\(tag) || echo FAIL:\(tag)")
            default:
                guard let url = item.url, let dev = item.device, let ino = item.inode else { throw AdminViolation.missing }
                let checked = try AdminValidator.validate(url)
                guard FileIdentity.of(checked.url) == FileIdentity(device: dev, inode: ino) else { throw AdminViolation.changed }
                let p = quote(checked.url.path)
                lines.append("[ \"$(/usr/bin/stat -f %d:%i \(p))\" = \(quote("\(dev):\(ino)")) ] && /bin/rm -rf -- \(p) && echo OK:\(tag) || echo FAIL:\(tag)")
            }
        }
        if purge {
            ids.append("purge")
            lines.append("/usr/sbin/purge >/dev/null 2>&1 && echo OK:purge || echo FAIL:purge")
        }
        return (lines.joined(separator: "; "), ids)
    }
}

#if canImport(AppKit)
public enum AdminRunner {
    public struct Outcome: Sendable {
        public let cancelled: Bool
        public let succeeded: Set<String>
        public let failed: Set<String>
        public let error: String?
    }

    /// Runs the script with administrator privileges. macOS shows its own
    /// password / Touch ID dialog. NSAppleScript must run on the main thread.
    @MainActor
    public static func run(script: String, ids: [String]) -> Outcome {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with prompt \"Tidy needs your permission to remove the files you selected.\" with administrator privileges"
        var errorInfo: NSDictionary?
        guard let apple = NSAppleScript(source: source) else {
            return Outcome(cancelled: false, succeeded: [], failed: Set(ids), error: "Could not prepare the command.")
        }
        let result = apple.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int
            let message = errorInfo[NSAppleScript.errorMessage] as? String
            if code == -128 { return Outcome(cancelled: true, succeeded: [], failed: [], error: nil) }
            return Outcome(cancelled: false, succeeded: [], failed: Set(ids), error: message)
        }
        var ok = Set<String>(), bad = Set<String>()
        for line in (result.stringValue ?? "").split(whereSeparator: \.isNewline) {
            if line.hasPrefix("OK:") { ok.insert(String(line.dropFirst(3))) }
            else if line.hasPrefix("FAIL:") { bad.insert(String(line.dropFirst(5))) }
        }
        return Outcome(cancelled: false, succeeded: ok, failed: Set(ids).subtracting(ok).union(bad), error: nil)
    }
}
#endif
