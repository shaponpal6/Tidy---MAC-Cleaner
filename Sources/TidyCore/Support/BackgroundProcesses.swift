import Foundation
import Darwin

/// A background helper (Gradle build helper, Node server) that holds files a
/// scan wants. It has no window, so the user cannot simply quit it.
public struct BackgroundProcess: Identifiable, Sendable, Hashable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let title: String
    /// The folder it was started in, to tell servers apart.
    public let folder: String
    let executable: String
}

public enum BackgroundKind: Sendable, Equatable {
    case java, node

    public init?(owner: String) {
        let lower = owner.lowercased()
        if lower.contains("java") || lower.contains("gradle") { self = .java }
        else if ["node", "npm", "npx"].contains(lower) { self = .node }
        else { return nil }
    }
}

public enum BackgroundProcesses {
    /// The helpers that can be stopped. For Java only build helpers (Gradle and
    /// Kotlin daemons), never other Java programs. For Node, servers started by
    /// the user: not ones that belong to an app, and not Tidy's own parents.
    public static func find(_ kind: BackgroundKind) -> [BackgroundProcess] {
        let mine = ancestors()
        return ProcessInspector.allPIDs().compactMap { pid -> BackgroundProcess? in
            guard !mine.contains(pid), ProcessInspector.ownerUID(pid) == getuid(),
                  let path = ProcessInspector.executablePath(pid) else { return nil }
            let name = (path as NSString).lastPathComponent.lowercased()
            guard let title = title(kind, name: name, path: path, arguments: { arguments(pid) }) else { return nil }
            return BackgroundProcess(pid: pid, title: title, folder: workingFolder(pid), executable: path)
        }
        .sorted { $0.pid < $1.pid }
    }

    /// Which processes count. Separate from `find` so it can be tested.
    static func title(_ kind: BackgroundKind, name: String, path: String, arguments: () -> [String]) -> String? {
        switch kind {
        case .java:
            guard name == "java" else { return nil }
            let args = arguments().joined(separator: " ")
            if args.contains("GradleDaemon") { return "Gradle build helper" }
            if args.contains("KotlinCompileDaemon") { return "Kotlin build helper" }
            return nil
        case .node:
            guard name == "node", !path.contains(".app/") else { return nil }
            let script = arguments().dropFirst().first { !$0.isEmpty && !$0.hasPrefix("-") }
            return "Node" + (script.map { " running \(($0 as NSString).lastPathComponent)" } ?? "")
        }
    }

    /// Asks each process to stop (the normal, polite signal; never forced).
    /// A process whose program changed since it was listed is left alone.
    @discardableResult
    public static func stop(_ processes: [BackgroundProcess]) -> Int {
        processes.filter { process in
            ProcessInspector.executablePath(process.pid) == process.executable && kill(process.pid, SIGTERM) == 0
        }.count
    }

    private static func ancestors() -> Set<Int32> {
        var result: Set<Int32> = []
        var pid = getpid()
        while pid > 1, !result.contains(pid) {
            result.insert(pid)
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { break }
            pid = Int32(info.pbsi_ppid)
        }
        return result
    }

    private static func workingFolder(_ pid: Int32) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private static func arguments(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        // Layout: argc, program path, padding zeros, then argv (and the environment).
        let count = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = 4
        while index < size && buffer[index] != 0 { index += 1 }
        while index < size && buffer[index] == 0 { index += 1 }
        var result: [String] = []
        while index < size && result.count < Int(count) {
            var end = index
            while end < size && buffer[end] != 0 { end += 1 }
            result.append(String(decoding: buffer[index..<end], as: UTF8.self))
            index = end + 1
        }
        return result
    }
}
