import Foundation
import Darwin

// MARK: - Live system numbers

public struct MemoryStats: Sendable {
    public let total: UInt64
    public let app: UInt64          // active + inactive that apps hold
    public let wired: UInt64
    public let compressed: UInt64
    public let free: UInt64
    public let swapUsed: UInt64
    public let swapTotal: UInt64
    /// 1 normal, 2 warning, 4 critical (kern.memorystatus_vm_pressure_level).
    public let pressureLevel: Int

    public var used: UInt64 { total > free ? total - free : 0 }
    public var pressureText: String {
        switch pressureLevel { case 4: "Critical"; case 2: "High"; default: "Normal" }
    }
}

public struct CPUStats: Sendable {
    public let user: Double, system: Double, idle: Double
    public var busy: Double { user + system }
}

public struct SystemSnapshot: Sendable {
    public let memory: MemoryStats?
    public let cpu: CPUStats?
    public let thermal: String
    public let uptime: TimeInterval
    public let loadAverage: Double
}

/// Reads memory and CPU from the kernel. CPU needs two samples, so keep one
/// sampler alive and call `sample()` repeatedly.
public final class SystemSampler: @unchecked Sendable {
    private var lastTicks: (UInt32, UInt32, UInt32, UInt32)?
    private let lock = NSLock()
    public init() {}

    public func sample() -> SystemSnapshot {
        lock.lock(); defer { lock.unlock() }
        var load = [Double](repeating: 0, count: 3)
        getloadavg(&load, 3)
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "Normal"
        case .fair: thermal = "Slightly warm"
        case .serious: thermal = "Hot, the Mac may slow down"
        case .critical: thermal = "Very hot"
        @unknown default: thermal = "Unknown"
        }
        return SystemSnapshot(memory: SystemSampler.memory(), cpu: cpu(), thermal: thermal,
                              uptime: ProcessInfo.processInfo.systemUptime, loadAverage: load[0])
    }

    private func cpu() -> CPUStats? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let now = (info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3)
        defer { lastTicks = now }
        guard let last = lastTicks else { return nil }
        let user = Double(now.0 &- last.0) + Double(now.3 &- last.3)
        let system = Double(now.1 &- last.1)
        let idle = Double(now.2 &- last.2)
        let total = user + system + idle
        guard total > 0 else { return nil }
        return CPUStats(user: user / total, system: system / total, idle: idle / total)
    }

    static func memory() -> MemoryStats? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = UInt64(sysconf(_SC_PAGESIZE))
        let total = ProcessInfo.processInfo.physicalMemory
        let free = (UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.speculative_count)) * page
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        var level: Int32 = 1
        var lsize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &lsize, nil, 0)
        return MemoryStats(total: total, app: UInt64(stats.active_count) * page, wired: UInt64(stats.wire_count) * page,
                           compressed: UInt64(stats.compressor_page_count) * page, free: min(free, total),
                           swapUsed: swap.xsu_used, swapTotal: swap.xsu_total, pressureLevel: Int(level))
    }
}

// MARK: - Processes

public struct ProcessUsage: Identifiable, Sendable, Hashable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let cpu: Double          // percent of one core
    public let memory: UInt64       // resident bytes
    /// Path of the .app this process belongs to, if any.
    public let appPath: String?
}

public enum ProcessLister {
    /// Top processes by CPU and by memory, from `ps`. Read only.
    public static func top(limit: Int = 12) -> (byCPU: [ProcessUsage], byMemory: [ProcessUsage]) {
        let out = ToolRunner.runAbsolute("/bin/ps", ["-Ao", "pid=,pcpu=,rss=,comm="], timeout: 10)
        guard out.ok else { return ([], []) }
        var merged: [String: ProcessUsage] = [:]     // group helpers under their app
        for line in out.text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let rss = UInt64(parts[2]) else { continue }
            let path = String(parts[3])
            var appPath: String?
            if let r = path.range(of: ".app/") { appPath = String(path[path.startIndex..<r.lowerBound]) + ".app" }
            let name = appPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? URL(fileURLWithPath: path).lastPathComponent
            let key = appPath ?? "\(name)#\(pid)"
            if let existing = merged[key] {
                merged[key] = ProcessUsage(pid: existing.pid, name: existing.name, cpu: existing.cpu + cpu,
                                           memory: existing.memory + rss * 1024, appPath: appPath)
            } else {
                merged[key] = ProcessUsage(pid: pid, name: name, cpu: cpu, memory: rss * 1024, appPath: appPath)
            }
        }
        let all = Array(merged.values)
        return (Array(all.sorted { $0.cpu > $1.cpu }.prefix(limit)), Array(all.sorted { $0.memory > $1.memory }.prefix(limit)))
    }
}

// MARK: - Startup items

public struct StartupItem: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let label: String
    public let path: String
    public let program: String?
    public let scope: String
    public let runsAtLoad: Bool
    /// False when the user turned it off with `launchctl disable`.
    public let enabled: Bool
    /// Only the user's own launch agents can be switched here.
    public var canToggle: Bool { scope == "You" }
}

public enum StartupManager {
    static let labelPattern = #"^[A-Za-z0-9._-]+$"#

    public static func list(env: TidyEnvironment) -> [StartupItem] {
        let disabled = disabledLabels()
        return AppInventory(env: env).loginItems().map {
            StartupItem(label: $0.label, path: $0.path, program: $0.program, scope: $0.scope,
                        runsAtLoad: $0.runsAtLoad, enabled: !disabled.contains($0.label))
        }
    }

    static func disabledLabels() -> Set<String> {
        let out = ToolRunner.runAbsolute("/bin/launchctl", ["print-disabled", "gui/\(getuid())"], timeout: 10)
        var result = Set<String>()
        for line in out.text.split(whereSeparator: \.isNewline) where line.contains("=> disabled") || line.contains("=> true") {
            if let a = line.firstIndex(of: "\""), let b = line[line.index(after: a)...].firstIndex(of: "\"") {
                result.insert(String(line[line.index(after: a)..<b]))
            }
        }
        return result
    }

    /// Turns a user launch agent off or on. Reversible: nothing is deleted.
    public static func setEnabled(_ item: StartupItem, enabled: Bool, env: TidyEnvironment) -> ToolOutput {
        guard item.canToggle, item.label.range(of: labelPattern, options: .regularExpression) != nil,
              item.path.hasPrefix(env.homePath("Library/LaunchAgents").path + "/") else {
            return ToolOutput(ok: false, text: "Only your own launch agents can be changed here.", bytes: nil)
        }
        let domain = "gui/\(getuid())"
        if enabled {
            _ = ToolRunner.runAbsolute("/bin/launchctl", ["enable", "\(domain)/\(item.label)"], timeout: 10)
            return ToolRunner.runAbsolute("/bin/launchctl", ["bootstrap", domain, item.path], timeout: 10)
        } else {
            let disable = ToolRunner.runAbsolute("/bin/launchctl", ["disable", "\(domain)/\(item.label)"], timeout: 10)
            _ = ToolRunner.runAbsolute("/bin/launchctl", ["bootout", "\(domain)/\(item.label)"], timeout: 10)
            return disable
        }
    }
}

// MARK: - Maintenance

/// Fixed maintenance commands. Nothing here is built from user input.
public struct MaintenanceAction: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let whenToUse: String
    public let warning: String?
    public let needsAdmin: Bool
    let executable: String
    let arguments: [String]
    /// Shell text for administrator actions.
    let adminCommand: String?

    public static let all: [MaintenanceAction] = [
        MaintenanceAction(id: "quicklook", title: "Reset Quick Look previews",
                          whenToUse: "File previews (Space bar) look wrong or are stuck.", warning: nil, needsAdmin: false,
                          executable: "/usr/bin/qlmanage", arguments: ["-r", "cache"], adminCommand: nil),
        MaintenanceAction(id: "launchservices", title: "Rebuild the “Open With” list",
                          whenToUse: "Open With shows duplicates or apps that no longer exist.",
                          warning: "Finder may need a minute to refresh icons.", needsAdmin: false,
                          executable: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                          arguments: ["-kill", "-r", "-domain", "local", "-domain", "user"], adminCommand: nil),
        MaintenanceAction(id: "dock", title: "Restart the Dock",
                          whenToUse: "Dock or Mission Control is glitchy.", warning: "The screen flickers for a second.",
                          needsAdmin: false, executable: "/usr/bin/killall", arguments: ["Dock"], adminCommand: nil),
        MaintenanceAction(id: "finder", title: "Restart Finder",
                          whenToUse: "Finder is frozen or slow.", warning: "Open Finder windows close.",
                          needsAdmin: false, executable: "/usr/bin/killall", arguments: ["Finder"], adminCommand: nil),
        MaintenanceAction(id: "dns", title: "Flush the DNS cache",
                          whenToUse: "A website will not load after a network or hosts-file change.", warning: nil,
                          needsAdmin: true, executable: "", arguments: [],
                          adminCommand: "/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder"),
        MaintenanceAction(id: "spotlight", title: "Rebuild the Spotlight index",
                          whenToUse: "Spotlight search misses files or is stuck.",
                          warning: "Searching is slow and the fans may run for an hour or more while it rebuilds.",
                          needsAdmin: true, executable: "", arguments: [], adminCommand: "/usr/bin/mdutil -E /")
    ]
}

public enum MaintenanceRunner {
    /// Runs a user-level action. Administrator ones go through `AdminRunner`.
    public static func run(_ action: MaintenanceAction) -> ToolOutput {
        guard !action.needsAdmin else { return ToolOutput(ok: false, text: "Needs administrator approval.", bytes: nil) }
        return ToolRunner.runAbsolute(action.executable, action.arguments, timeout: 60)
    }

    public static func adminScript(for action: MaintenanceAction) -> String? {
        guard action.needsAdmin, let command = action.adminCommand else { return nil }
        return "(\(command)) >/dev/null 2>&1 && echo OK:\(action.id) || echo FAIL:\(action.id)"
    }
}

public enum DiskHealth {
    /// SMART status line of the startup disk, if macOS reports one.
    public static func smartStatus() -> String {
        let out = ToolRunner.runAbsolute("/usr/sbin/diskutil", ["info", "/"], timeout: 15)
        for line in out.text.split(whereSeparator: \.isNewline) where line.contains("SMART Status") {
            return line.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "Unknown"
        }
        return "Not reported"
    }
}
