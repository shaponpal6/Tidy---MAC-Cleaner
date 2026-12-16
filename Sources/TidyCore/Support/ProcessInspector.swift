import Foundation
import Darwin

/// A snapshot of running processes, used to skip caches of running apps and
/// developer temp files whose owner is still running (safety rule 6).
public struct ProcessSnapshot: Sendable {
    /// Lowercased executable names, e.g. "node", "xcode", "google chrome".
    public let executableNames: Set<String>
    /// Lowercased bundle identifiers of running app bundles.
    public let bundleIdentifiers: Set<String>
    /// Lowercased bundle display names, e.g. "slack".
    public let bundleNames: Set<String>

    public init(executableNames: Set<String>, bundleIdentifiers: Set<String>, bundleNames: Set<String>) {
        self.executableNames = executableNames
        self.bundleIdentifiers = bundleIdentifiers
        self.bundleNames = bundleNames
    }

    public static let empty = ProcessSnapshot(executableNames: [], bundleIdentifiers: [], bundleNames: [])

    public func isRunning(executable name: String) -> Bool {
        executableNames.contains(name.lowercased())
    }

    public func isRunning(bundleID: String) -> Bool {
        bundleIdentifiers.contains(bundleID.lowercased())
    }

    /// True when any running app looks like the owner of a cache folder name.
    /// Matches bundle IDs ("com.tinyspeck.slackmacgap") and app names ("Slack").
    public func ownsCacheFolder(named folder: String) -> Bool {
        let name = folder.lowercased()
        if bundleIdentifiers.contains(name) { return true }
        if bundleIdentifiers.contains(where: { name.hasPrefix($0 + ".") }) { return true }
        if bundleNames.contains(name) || executableNames.contains(name) { return true }
        return false
    }

    /// Captures the real Mac's processes for the current user.
    public static func capture() -> ProcessSnapshot {
        var executables = Set<String>()
        var bundleIDs = Set<String>()
        var bundleNames = Set<String>()
        var seenBundles = Set<String>()
        for pid in ProcessInspector.allPIDs() {
            guard let path = ProcessInspector.executablePath(pid) else { continue }
            let url = URL(fileURLWithPath: path)
            executables.insert(url.lastPathComponent.lowercased())
            // Find the enclosing .app bundle, if any.
            var candidate = url
            while candidate.path != "/" {
                if candidate.pathExtension == "app" {
                    if !seenBundles.contains(candidate.path) {
                        seenBundles.insert(candidate.path)
                        if let bundle = Bundle(url: candidate) {
                            if let id = bundle.bundleIdentifier { bundleIDs.insert(id.lowercased()) }
                        }
                        bundleNames.insert(candidate.deletingPathExtension().lastPathComponent.lowercased())
                    }
                    break
                }
                candidate = candidate.deletingLastPathComponent()
            }
        }
        return ProcessSnapshot(executableNames: executables, bundleIdentifiers: bundleIDs, bundleNames: bundleNames)
    }
}

/// Paths of files that are open right now (safety rule 6).
public struct OpenFilesSnapshot: Sendable {
    let paths: [String]   // lowercased, sorted

    public init(paths: [String]) {
        self.paths = paths.map { $0.lowercased() }.sorted()
    }

    public static let empty = OpenFilesSnapshot(paths: [])

    /// True if the file, or anything inside the folder, is open.
    public func anyOpen(at url: URL) -> Bool {
        var candidates = [url.path.lowercased()]
        if let real = PathValidator.realPath(url)?.path.lowercased(), real != candidates[0] {
            candidates.append(real)
        }
        for base in candidates {
            let prefix = base.hasSuffix("/") ? base : base + "/"
            // Binary search for the first path >= base.
            var low = 0, high = paths.count
            while low < high {
                let mid = (low + high) / 2
                if paths[mid] < base { low = mid + 1 } else { high = mid }
            }
            var index = low
            while index < paths.count {
                let path = paths[index]
                if path == base || path.hasPrefix(prefix) { return true }
                if !path.hasPrefix(base) { break }
                index += 1
            }
        }
        return false
    }

    /// Every vnode path open in the current user's processes.
    public static func capture() -> OpenFilesSnapshot {
        var result: [String] = []
        let myUID = getuid()
        for pid in ProcessInspector.allPIDs() where pid > 0 {
            guard ProcessInspector.ownerUID(pid) == myUID else { continue }
            result += ProcessInspector.openVnodePaths(pid)
        }
        return OpenFilesSnapshot(paths: result)
    }
}

/// Thin wrappers around libproc.
enum ProcessInspector {
    static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count))).filter { $0 > 0 }
    }

    static func executablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    static func ownerUID(_ pid: pid_t) -> uid_t? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        let result = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size)
        guard result == size else { return nil }
        return info.pbsi_uid
    }

    static func openVnodePaths(_ pid: pid_t) -> [String] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let got = fds.withUnsafeMutableBytes { buffer in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard got > 0 else { return [] }
        var paths: [String] = []
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
            var vnode = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            let read = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDVNODEPATHINFO, &vnode, size)
            guard read == size else { continue }
            let path = withUnsafeBytes(of: &vnode.pvip.vip_path) { raw -> String in
                let chars = raw.bindMemory(to: CChar.self)
                return String(cString: chars.baseAddress!)
            }
            if !path.isEmpty { paths.append(path) }
        }
        return paths
    }
}
